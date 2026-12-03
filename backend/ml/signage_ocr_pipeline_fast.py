from __future__ import annotations

import os
import logging
from time import perf_counter
import tempfile
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Dict, List, Tuple

from PIL import Image

from .signage_ocr_pipeline import (
    _add_rescue_psm7_penalty,
    _add_selector_v2_scores,
    _add_v4_scores,
    _apply_treatment,
    _candidate_quality,
    _default_model_path,
    _find_tesseract,
    _image_digest,
    _load_image,
    _locate_english_model,
    _prepare_tessdata,
    _run_tesseract_tsv,
    normalize_text,
)
from .preprocessing import preprocess_image
from .signage_localizer_v1 import preprocess_signage_image_with_status
from .signage_localizer_v2 import preprocess_signage_image_v2_with_status
from .signage_localizer_v3 import preprocess_signage_image_v3_with_status


_LOG = logging.getLogger("uvicorn.error")
TESSERACT_JOB_TIMEOUT_SECONDS = 45
FAST_ACCEPT_SCORE = 0.65
FAST_PSMS = (6, 11)

# Deliberately pruned from the 96-candidate research ensemble.
# Development evidence showed these three treatments gave most of the useful
# runtime gains while avoiding the expensive 96-job full rescue.
MEDIUM_TREATMENTS = (
    "base",
    "denoise",
    "clahe",
)

MEDIUM_PSMS = (6, 11)


@dataclass(frozen=True)
class FastSignageOCRResult:
    text: str
    selector_score: float
    pipeline: str
    treatment: str
    psm: int
    language: str
    localization_status: str
    stage: str
    candidate_count: int
    unique_ocr_jobs: int
    fast_candidate_count: int
    fast_unique_ocr_jobs: int
    fast_score: float
    mixed_english_available: bool

    def to_dict(self) -> dict:
        return asdict(self)


def _limit_long_edge(image: Image.Image, max_side: int | None) -> Image.Image:
    """Downsample only when needed; keep the aspect ratio and image mode."""
    if max_side is None:
        return image
    if max_side < 1:
        raise ValueError("OCR image limit must be positive.")
    if max(image.size) <= max_side:
        return image
    result = image.copy()
    result.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
    return result


def _build_source_images(rgb: Image.Image) -> Dict[str, tuple]:
    old_img = preprocess_image(rgb.copy())

    v1_img, v1_status = (
        preprocess_signage_image_with_status(
            rgb.copy()
        )
    )

    v2_img, v2_status = (
        preprocess_signage_image_v2_with_status(
            rgb.copy()
        )
    )

    v3_img, v3_status = (
        preprocess_signage_image_v3_with_status(
            rgb.copy()
        )
    )

    return {
        "old": (
            old_img,
            "full_image",
        ),
        "v1": (
            v1_img,
            "roi" if v1_status else "fallback",
        ),
        "v2": (
            v2_img,
            str(v2_status),
        ),
        "v3": (
            v3_img,
            str(v3_status),
        ),
    }


def _prepare_candidates(
    source_images: Dict[str, tuple],
    *,
    treatments: tuple[str, ...],
    psms: tuple[int, ...],
    custom_model: Path,
) -> List[dict]:
    """
    Runtime candidates are custom-model only.

    Mixed English remains available in the research/full rescue code, but is
    intentionally not part of this low-latency web path because the development
    selector was over-selecting it and it adds more OCR jobs.
    """
    prepared: List[dict] = []

    for base_pipeline, (
        processed,
        status,
    ) in source_images.items():
        for treatment in treatments:
            treated = _apply_treatment(
                processed,
                treatment,
            )

            digest = _image_digest(
                treated
            )

            for psm in psms:
                prepared.append(
                    {
                        "base_pipeline": base_pipeline,
                        "pipeline": (
                            f"{base_pipeline}|"
                            f"{treatment}|custom"
                        ),
                        "treatment": treatment,
                        "language": custom_model.stem,
                        "language_label": "custom",
                        "psm": psm,
                        "status": status,
                        "image": treated,
                        "digest": digest,
                    }
                )

    return prepared


def _job_key(candidate: dict) -> tuple:
    return (
        candidate["digest"],
        candidate["language"],
        candidate["psm"],
    )


def _run_missing_jobs(
    prepared: List[dict],
    *,
    ocr_cache: Dict[
        tuple,
        Tuple[str, list],
    ],
    tesseract_exe: str,
    tessdata_dir: Path,
    workers: int,
) -> int:
    unique_jobs: Dict[
        tuple,
        dict,
    ] = {}

    for candidate in prepared:
        key = _job_key(
            candidate
        )

        if key not in ocr_cache:
            unique_jobs.setdefault(
                key,
                candidate,
            )

    if not unique_jobs:
        return 0

    worker_count = max(
        1,
        min(
            workers,
            len(unique_jobs),
        ),
    )

    with ThreadPoolExecutor(
        max_workers=worker_count
    ) as executor:
        future_to_key = {
            executor.submit(
                _run_tesseract_tsv,
                tesseract_exe,
                candidate["image"],
                tessdata_dir,
                candidate["language"],
                candidate["psm"],
                timeout_seconds=TESSERACT_JOB_TIMEOUT_SECONDS,
                thread_limit=1,
            ): key
            for key, candidate
            in unique_jobs.items()
        }

        try:
            for future in as_completed(future_to_key):
                key = future_to_key[future]
                ocr_cache[key] = future.result()
        except Exception:
            for pending in future_to_key:
                pending.cancel()
            raise

    return len(
        unique_jobs
    )


def _materialize_and_score(
    prepared: List[dict],
    ocr_cache: Dict[
        tuple,
        Tuple[str, list],
    ],
) -> List[dict]:
    candidates: List[dict] = []

    for item in prepared:
        key = _job_key(
            item
        )

        text, words = (
            ocr_cache[key]
        )

        candidate = {
            name: value
            for name, value
            in item.items()
            if name not in {
                "image",
                "digest",
            }
        }

        candidate["text"] = text
        candidate["words"] = words

        candidate["quality"] = (
            _candidate_quality(
                text,
                words,
            )
        )

        candidates.append(
            candidate
        )

    _add_v4_scores(
        candidates
    )

    _add_rescue_psm7_penalty(
        candidates
    )

    _add_selector_v2_scores(
        candidates
    )

    return candidates


def _make_result(
    selected: dict,
    *,
    stage: str,
    candidate_count: int,
    unique_ocr_jobs: int,
    fast_candidate_count: int,
    fast_unique_ocr_jobs: int,
    fast_score: float,
    english_available: bool,
) -> FastSignageOCRResult:
    return FastSignageOCRResult(
        text=normalize_text(
            selected["text"]
        ),
        selector_score=round(
            float(
                selected[
                    "selector_v2_score"
                ]
            ),
            6,
        ),
        pipeline=selected[
            "base_pipeline"
        ],
        treatment=selected[
            "treatment"
        ],
        psm=int(
            selected["psm"]
        ),
        language=selected[
            "language_label"
        ],
        localization_status=selected[
            "status"
        ],
        stage=stage,
        candidate_count=candidate_count,
        unique_ocr_jobs=unique_ocr_jobs,
        fast_candidate_count=fast_candidate_count,
        fast_unique_ocr_jobs=fast_unique_ocr_jobs,
        fast_score=round(
            float(
                fast_score
            ),
            6,
        ),
        mixed_english_available=(
            english_available
        ),
    )


def extract_signage_text_fast(
    image: (
        Image.Image
        | bytes
        | bytearray
        | str
        | Path
    ),
    *,
    model_path: (
        str
        | Path
        | None
    ) = None,
    tesseract_cmd: (
        str
        | None
    ) = None,
    max_workers: (
        int
        | None
    ) = None,
    fast_accept_score: float = (
        FAST_ACCEPT_SCORE
    ),
    max_input_side: int | None = None,
    max_candidate_side: int | None = None,
    include_debug_candidates: (
        bool
    ) = False,
):
    """
    Low-latency bisayaON web runtime.

    Stage 1:
        8 jobs:
        OLD/V1/V2/V3
        x base
        x PSM 6/11
        x custom model

        Strong result (score >= 0.65):
            return immediately.

    Stage 2:
        24 jobs TOTAL, including the 8 already completed:
        OLD/V1/V2/V3
        x base/denoise/CLAHE
        x PSM 6/11
        x custom model

        Stage-1 jobs are reused from cache.

    This runtime intentionally DOES NOT run the 96-candidate full research
    rescue. The full ensemble remains available for offline development.

    No ground truth, oracle, CER/WER, or development CSV is used.
    """
    rgb = _load_image(
        image
    )

    original_size = rgb.size
    rgb = _limit_long_edge(rgb, max_input_side)
    if rgb.size != original_size:
        _LOG.info("Signage OCR input resize: %sx%s -> %sx%s",
                  *original_size, *rgb.size)

    custom_model = (
        Path(
            model_path
        )
        .expanduser()
        .resolve()
        if model_path
        else _default_model_path()
    )

    if not custom_model.exists():
        raise FileNotFoundError(
            "Signage model not found. Expected:\n"
            f"{custom_model}\n"
            "Copy ceb_signage_2000.traineddata into backend/tessdata "
            "or set BISAYAON_SIGNAGE_MODEL."
        )

    tesseract_exe = (
        _find_tesseract(
            tesseract_cmd
        )
    )

    english_model = (
        _locate_english_model(
            tesseract_exe
        )
    )

    prep_started = perf_counter()
    source_images = (
        _build_source_images(
            rgb
        )
    )

    if max_candidate_side is not None:
        for pipeline, (processed, status) in source_images.items():
            limited = _limit_long_edge(processed, max_candidate_side)
            if limited.size != processed.size:
                _LOG.info("Signage OCR candidate resize: %s %sx%s -> %sx%s",
                          pipeline, *processed.size, *limited.size)
            source_images[pipeline] = (limited, status)

    _LOG.info("Signage localization/preprocessing: %.2fs", perf_counter() - prep_started)

    configured_workers = (
        max_workers
        or int(
            os.getenv(
                "BISAYAON_OCR_WORKERS",
                "8",
            )
        )
    )

    workers = max(
        1,
        configured_workers,
    )

    fast_prepared = (
        _prepare_candidates(
            source_images,
            treatments=("base",),
            psms=FAST_PSMS,
            custom_model=custom_model,
        )
    )

    ocr_cache: Dict[
        tuple,
        Tuple[str, list],
    ] = {}

    with tempfile.TemporaryDirectory(
        prefix="bisayaon_fast_tessdata_"
    ) as temp_string:
        tessdata_dir = (
            _prepare_tessdata(
                Path(temp_string),
                custom_model,
                english_model,
            )
        )

        stage_started = perf_counter()
        fast_jobs = (
            _run_missing_jobs(
                fast_prepared,
                ocr_cache=ocr_cache,
                tesseract_exe=tesseract_exe,
                tessdata_dir=tessdata_dir,
                workers=workers,
            )
        )

        _LOG.info("Signage fast OCR: jobs=%s elapsed=%.2fs", fast_jobs, perf_counter() - stage_started)

        fast_candidates = (
            _materialize_and_score(
                fast_prepared,
                ocr_cache,
            )
        )

        fast_selected = max(
            fast_candidates,
            key=lambda item: item[
                "selector_v2_score"
            ],
        )

        fast_score = float(
            fast_selected[
                "selector_v2_score"
            ]
        )

        if (
            fast_score
            >= fast_accept_score
            and normalize_text(
                fast_selected[
                    "text"
                ]
            )
        ):
            result = _make_result(
                fast_selected,
                stage="fast",
                candidate_count=len(
                    fast_candidates
                ),
                unique_ocr_jobs=len(
                    ocr_cache
                ),
                fast_candidate_count=len(
                    fast_candidates
                ),
                fast_unique_ocr_jobs=(
                    fast_jobs
                ),
                fast_score=fast_score,
                english_available=(
                    english_model
                    is not None
                ),
            )

            if include_debug_candidates:
                return (
                    result,
                    {
                        "fast": (
                            fast_candidates
                        ),
                        "medium": None,
                    },
                )

            return result

        stage_started = perf_counter()
        medium_prepared = (
            _prepare_candidates(
                source_images,
                treatments=(
                    MEDIUM_TREATMENTS
                ),
                psms=MEDIUM_PSMS,
                custom_model=custom_model,
            )
        )

        _run_missing_jobs(
            medium_prepared,
            ocr_cache=ocr_cache,
            tesseract_exe=tesseract_exe,
            tessdata_dir=tessdata_dir,
            workers=workers,
        )

        _LOG.info("Signage extended preparation/OCR: %.2fs", perf_counter() - stage_started)

        medium_candidates = (
            _materialize_and_score(
                medium_prepared,
                ocr_cache,
            )
        )

        selected = max(
            medium_candidates,
            key=lambda item: item[
                "selector_v2_score"
            ],
        )

        result = _make_result(
            selected,
            stage="medium",
            candidate_count=len(
                medium_candidates
            ),
            unique_ocr_jobs=len(
                ocr_cache
            ),
            fast_candidate_count=len(
                fast_candidates
            ),
            fast_unique_ocr_jobs=(
                fast_jobs
            ),
            fast_score=fast_score,
            english_available=(
                english_model
                is not None
            ),
        )

        if include_debug_candidates:
            return (
                result,
                {
                    "fast": (
                        fast_candidates
                    ),
                    "medium": (
                        medium_candidates
                    ),
                },
            )

        return result

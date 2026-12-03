from __future__ import annotations

import os
import tempfile
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Dict, List, Tuple

from PIL import Image

from .signage_ocr_pipeline import (
    TREATMENTS,
    PSM_OPTIONS,
    MIXED_LANGUAGE_TREATMENTS,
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


# Conservative development-set threshold.
# Freeze this value before testing unseen final/user-test photos.
FAST_ACCEPT_SCORE = 0.65

FAST_PSMS = (6, 11)


@dataclass(frozen=True)
class StagedSignageOCRResult:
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


def _build_source_images(rgb: Image.Image) -> Dict[str, tuple]:
    old_img = preprocess_image(rgb.copy())
    v1_img, v1_status = preprocess_signage_image_with_status(rgb.copy())
    v2_img, v2_status = preprocess_signage_image_v2_with_status(rgb.copy())
    v3_img, v3_status = preprocess_signage_image_v3_with_status(rgb.copy())

    return {
        "old": (old_img, "full_image"),
        "v1": (v1_img, "roi" if v1_status else "fallback"),
        "v2": (v2_img, str(v2_status)),
        "v3": (v3_img, str(v3_status)),
    }


def _prepare_fast_candidates(
    source_images: Dict[str, tuple],
    custom_model: Path,
) -> List[dict]:
    """
    Stage 1: 4 localizations x PSM 6/11 x custom model only = 8 candidates.

    No CLAHE/Otsu/denoise/mixed-English yet. This is intentionally small.
    """
    prepared: List[dict] = []

    for base_pipeline, (processed, status) in source_images.items():
        treated = _apply_treatment(processed, "base")
        digest = _image_digest(treated)

        for psm in FAST_PSMS:
            prepared.append(
                {
                    "base_pipeline": base_pipeline,
                    "pipeline": f"{base_pipeline}|base|custom",
                    "treatment": "base",
                    "language": custom_model.stem,
                    "language_label": "custom",
                    "psm": psm,
                    "status": status,
                    "image": treated,
                    "digest": digest,
                }
            )

    return prepared


def _prepare_full_candidates(
    source_images: Dict[str, tuple],
    custom_model: Path,
    english_model: Path | None,
) -> List[dict]:
    prepared: List[dict] = []

    for base_pipeline, (processed, status) in source_images.items():
        for treatment in TREATMENTS:
            treated = _apply_treatment(processed, treatment)
            digest = _image_digest(treated)

            language_variants = [(custom_model.stem, "custom")]

            if (
                english_model is not None
                and treatment in MIXED_LANGUAGE_TREATMENTS
            ):
                language_variants.append(
                    (f"{custom_model.stem}+eng", "custom+eng")
                )

            for language, language_label in language_variants:
                for psm in PSM_OPTIONS:
                    prepared.append(
                        {
                            "base_pipeline": base_pipeline,
                            "pipeline": (
                                f"{base_pipeline}|{treatment}|{language_label}"
                            ),
                            "treatment": treatment,
                            "language": language,
                            "language_label": language_label,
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
    ocr_cache: Dict[tuple, Tuple[str, list]],
    tesseract_exe: str,
    tessdata_dir: Path,
    workers: int,
) -> int:
    unique_jobs: Dict[tuple, dict] = {}

    for candidate in prepared:
        key = _job_key(candidate)

        if key not in ocr_cache:
            unique_jobs.setdefault(key, candidate)

    if not unique_jobs:
        return 0

    worker_count = max(
        1,
        min(workers, len(unique_jobs)),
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
            ): key
            for key, candidate in unique_jobs.items()
        }

        for future in as_completed(future_to_key):
            key = future_to_key[future]
            ocr_cache[key] = future.result()

    return len(unique_jobs)


def _materialize_and_score(
    prepared: List[dict],
    ocr_cache: Dict[tuple, Tuple[str, list]],
) -> List[dict]:
    candidates: List[dict] = []

    for item in prepared:
        key = _job_key(item)
        text, words = ocr_cache[key]

        candidate = {
            name: value
            for name, value in item.items()
            if name not in {"image", "digest"}
        }

        candidate["text"] = text
        candidate["words"] = words
        candidate["quality"] = _candidate_quality(
            text,
            words,
        )

        candidates.append(candidate)

    _add_v4_scores(candidates)
    _add_rescue_psm7_penalty(candidates)
    _add_selector_v2_scores(candidates)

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
) -> StagedSignageOCRResult:
    return StagedSignageOCRResult(
        text=normalize_text(selected["text"]),
        selector_score=round(
            float(selected["selector_v2_score"]),
            6,
        ),
        pipeline=selected["base_pipeline"],
        treatment=selected["treatment"],
        psm=int(selected["psm"]),
        language=selected["language_label"],
        localization_status=selected["status"],
        stage=stage,
        candidate_count=candidate_count,
        unique_ocr_jobs=unique_ocr_jobs,
        fast_candidate_count=fast_candidate_count,
        fast_unique_ocr_jobs=fast_unique_ocr_jobs,
        fast_score=round(float(fast_score), 6),
        mixed_english_available=english_available,
    )


def extract_signage_text_staged(
    image: Image.Image | bytes | bytearray | str | Path,
    *,
    model_path: str | Path | None = None,
    tesseract_cmd: str | None = None,
    max_workers: int | None = None,
    fast_accept_score: float = FAST_ACCEPT_SCORE,
    include_debug_candidates: bool = False,
):
    """
    Production-oriented two-stage signage OCR.

    Stage 1:
      - 8 OCR candidates
      - base treatment only
      - custom model only
      - OLD/V1/V2/V3 x PSM 6/11
      - return immediately if selector score >= fast_accept_score

    Stage 2:
      - only when Stage 1 is uncertain
      - runs the remaining rescue ensemble jobs
      - reuses Stage 1 OCR results instead of rerunning them
      - final selection uses the same frozen Selector V2 logic

    No ground truth, CER/WER, oracle, or development CSVs are used.
    """
    rgb = _load_image(image)

    custom_model = (
        Path(model_path).expanduser().resolve()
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

    tesseract_exe = _find_tesseract(
        tesseract_cmd
    )

    english_model = _locate_english_model(
        tesseract_exe
    )

    source_images = _build_source_images(
        rgb
    )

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

    fast_prepared = _prepare_fast_candidates(
        source_images,
        custom_model,
    )

    ocr_cache: Dict[
        tuple,
        Tuple[str, list],
    ] = {}

    with tempfile.TemporaryDirectory(
        prefix="bisayaon_staged_tessdata_"
    ) as temp_string:
        tessdata_dir = _prepare_tessdata(
            Path(temp_string),
            custom_model,
            english_model,
        )

        fast_jobs = _run_missing_jobs(
            fast_prepared,
            ocr_cache=ocr_cache,
            tesseract_exe=tesseract_exe,
            tessdata_dir=tessdata_dir,
            workers=workers,
        )

        fast_candidates = _materialize_and_score(
            fast_prepared,
            ocr_cache,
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

        # Conservative fast exit.
        if (
            fast_score >= fast_accept_score
            and normalize_text(
                fast_selected["text"]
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
                fast_unique_ocr_jobs=fast_jobs,
                fast_score=fast_score,
                english_available=(
                    english_model is not None
                ),
            )

            if include_debug_candidates:
                return (
                    result,
                    {
                        "fast": fast_candidates,
                        "full": None,
                    },
                )

            return result

        # Stage 2: build full rescue family.
        # Stage-1 OCR jobs remain in ocr_cache and are not repeated.
        full_prepared = _prepare_full_candidates(
            source_images,
            custom_model,
            english_model,
        )

        _run_missing_jobs(
            full_prepared,
            ocr_cache=ocr_cache,
            tesseract_exe=tesseract_exe,
            tessdata_dir=tessdata_dir,
            workers=workers,
        )

        full_candidates = _materialize_and_score(
            full_prepared,
            ocr_cache,
        )

        selected = max(
            full_candidates,
            key=lambda item: item[
                "selector_v2_score"
            ],
        )

        result = _make_result(
            selected,
            stage="rescue",
            candidate_count=len(
                full_candidates
            ),
            unique_ocr_jobs=len(
                ocr_cache
            ),
            fast_candidate_count=len(
                fast_candidates
            ),
            fast_unique_ocr_jobs=fast_jobs,
            fast_score=fast_score,
            english_available=(
                english_model is not None
            ),
        )

        if include_debug_candidates:
            return (
                result,
                {
                    "fast": fast_candidates,
                    "full": full_candidates,
                },
            )

        return result

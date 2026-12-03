from __future__ import annotations

import hashlib
import os
import re
import shutil
import subprocess
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Sequence, Tuple

import cv2
import numpy as np
from PIL import Image

from .preprocessing import preprocess_image
from .signage_localizer_v1 import preprocess_signage_image_with_status
from .signage_localizer_v2 import preprocess_signage_image_v2_with_status
from .signage_localizer_v3 import preprocess_signage_image_v3_with_status


TREATMENTS = (
    "base",
    "clahe",
    "otsu",
    "adaptive",
    "denoise",
    "clahe_otsu",
)

PSM_OPTIONS = (6, 7, 11)
MIXED_LANGUAGE_TREATMENTS = {"base", "clahe"}


@dataclass(frozen=True)
class SignageOCRResult:
    text: str
    selector_score: float
    pipeline: str
    treatment: str
    psm: int
    language: str
    localization_status: str
    candidate_count: int
    unique_ocr_jobs: int
    mixed_english_available: bool

    def to_dict(self) -> dict:
        return asdict(self)


def normalize_text(text: str) -> str:
    return " ".join(
        str(text or "")
        .replace("\r\n", "\n")
        .replace("\r", "\n")
        .split()
    )


def _normalized_tokens(text: str) -> List[str]:
    return re.findall(
        r"[A-Za-zÀ-ÖØ-öø-ÿ0-9]+",
        normalize_text(text).upper(),
    )


def _levenshtein_distance(a: Sequence, b: Sequence) -> int:
    if len(a) < len(b):
        a, b = b, a

    previous = list(range(len(b) + 1))

    for i, item_a in enumerate(a, start=1):
        current = [i]

        for j, item_b in enumerate(b, start=1):
            current.append(
                min(
                    current[j - 1] + 1,
                    previous[j] + 1,
                    previous[j - 1] + (item_a != item_b),
                )
            )

        previous = current

    return previous[-1]


def _normalized_similarity(a: str, b: str) -> float:
    a = normalize_text(a)
    b = normalize_text(b)

    if not a or not b:
        return 0.0

    distance = _levenshtein_distance(list(a), list(b))
    denominator = max(len(a), len(b), 1)
    return max(0.0, 1.0 - distance / denominator)


def _parse_tsv(tsv_text: str) -> Tuple[str, List[Tuple[str, float]]]:
    lines = tsv_text.splitlines()

    if not lines:
        return "", []

    words: List[Tuple[str, float]] = []

    for line in lines[1:]:
        parts = line.split("\t")

        if len(parts) < 12:
            continue

        try:
            level = int(parts[0])
            confidence = float(parts[10])
        except (ValueError, IndexError):
            continue

        if level != 5:
            continue

        word = parts[11].strip()

        if word:
            words.append((word, confidence))

    return normalize_text(" ".join(word for word, _ in words)), words


def _weighted_mean_confidence(words: List[Tuple[str, float]]) -> float:
    weighted_sum = 0.0
    total_weight = 0.0

    for word, confidence in words:
        if confidence < 0:
            continue

        weight = max(1, sum(ch.isalnum() for ch in word))
        weighted_sum += confidence * weight
        total_weight += weight

    return weighted_sum / total_weight if total_weight else 0.0


def _candidate_quality(text: str, words: List[Tuple[str, float]]) -> Dict[str, float]:
    text = normalize_text(text)

    if not text:
        return {
            "confidence": 0.0,
            "high_conf_ratio": 0.0,
            "alpha_ratio": 0.0,
            "word_quality": 0.0,
            "single_char_ratio": 1.0,
            "weird_ratio": 1.0,
            "amount_score": 0.0,
            "token_count": 0,
            "char_count": 0,
            "base_score": -1.0,
        }

    nonspace = [ch for ch in text if not ch.isspace()]
    alpha_count = sum(ch.isalpha() for ch in nonspace)
    normal_punctuation = set(".,!?;:'\"-/()&:")
    weird_count = sum(
        not (ch.isalnum() or ch in normal_punctuation)
        for ch in nonspace
    )

    alpha_ratio = alpha_count / len(nonspace) if nonspace else 0.0
    weird_ratio = weird_count / len(nonspace) if nonspace else 1.0

    text_tokens = text.split()
    useful_tokens = [
        token
        for token in text_tokens
        if (
            sum(ch.isalpha() for ch in token) >= 2
            or sum(ch.isdigit() for ch in token) >= 2
        )
    ]
    single_char_tokens = [
        token
        for token in text_tokens
        if len("".join(ch for ch in token if ch.isalnum())) <= 1
    ]

    word_quality = len(useful_tokens) / len(text_tokens) if text_tokens else 0.0
    single_char_ratio = (
        len(single_char_tokens) / len(text_tokens)
        if text_tokens
        else 1.0
    )

    valid_confidences = [confidence for _, confidence in words if confidence >= 0]
    high_conf_ratio = (
        sum(confidence >= 60 for confidence in valid_confidences)
        / len(valid_confidences)
        if valid_confidences
        else 0.0
    )

    confidence = _weighted_mean_confidence(words) / 100.0
    alpha_chars = sum(ch.isalpha() for ch in text)
    amount_score = min(alpha_chars / 18.0, 1.0)

    base_score = (
        0.42 * confidence
        + 0.16 * high_conf_ratio
        + 0.15 * alpha_ratio
        + 0.12 * word_quality
        + 0.15 * amount_score
    )

    base_score -= 0.22 * single_char_ratio
    base_score -= 0.35 * min(weird_ratio / 0.20, 1.0)

    if len(text_tokens) > 45:
        base_score -= min((len(text_tokens) - 45) / 120.0, 0.25)

    if len(text) > 350:
        base_score -= min((len(text) - 350) / 900.0, 0.20)

    return {
        "confidence": confidence,
        "high_conf_ratio": high_conf_ratio,
        "alpha_ratio": alpha_ratio,
        "word_quality": word_quality,
        "single_char_ratio": single_char_ratio,
        "weird_ratio": weird_ratio,
        "amount_score": amount_score,
        "token_count": len(text_tokens),
        "char_count": len(text),
        "base_score": base_score,
    }


def _pil_gray(image: Image.Image) -> np.ndarray:
    return np.asarray(image.convert("L"), dtype=np.uint8)


def _to_pil(gray: np.ndarray) -> Image.Image:
    return Image.fromarray(gray.astype(np.uint8), mode="L")


def _apply_treatment(image: Image.Image, treatment: str) -> Image.Image:
    gray = _pil_gray(image)

    if treatment == "base":
        return _to_pil(gray)

    if treatment == "clahe":
        clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))
        return _to_pil(clahe.apply(gray))

    if treatment == "otsu":
        blurred = cv2.GaussianBlur(gray, (3, 3), 0)
        _, binary = cv2.threshold(
            blurred,
            0,
            255,
            cv2.THRESH_BINARY + cv2.THRESH_OTSU,
        )
        return _to_pil(binary)

    if treatment == "adaptive":
        binary = cv2.adaptiveThreshold(
            gray,
            255,
            cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
            cv2.THRESH_BINARY,
            31,
            13,
        )
        return _to_pil(binary)

    if treatment == "denoise":
        denoised = cv2.bilateralFilter(gray, 7, 45, 45)
        return _to_pil(denoised)

    if treatment == "clahe_otsu":
        clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))
        enhanced = clahe.apply(gray)
        blurred = cv2.GaussianBlur(enhanced, (3, 3), 0)
        _, binary = cv2.threshold(
            blurred,
            0,
            255,
            cv2.THRESH_BINARY + cv2.THRESH_OTSU,
        )
        return _to_pil(binary)

    raise ValueError(f"Unknown treatment: {treatment}")


def _image_digest(image: Image.Image) -> str:
    array = np.asarray(image.convert("L"), dtype=np.uint8)
    digest = hashlib.sha1()
    digest.update(str(array.shape).encode("ascii"))
    digest.update(array.tobytes())
    return digest.hexdigest()


def _find_tesseract(explicit: str | None = None) -> str:
    explicit = explicit or os.getenv("BISAYAON_TESSERACT_CMD")

    if explicit:
        explicit_path = Path(explicit)
        if explicit_path.exists():
            return str(explicit_path)
        found = shutil.which(explicit)
        if found:
            return found
        raise FileNotFoundError(f"Tesseract executable not found: {explicit}")

    found = shutil.which("tesseract")
    if found:
        return found

    for candidate in (
        Path(r"C:\Program Files\Tesseract-OCR\tesseract.exe"),
        Path(r"C:\Program Files (x86)\Tesseract-OCR\tesseract.exe"),
    ):
        if candidate.exists():
            return str(candidate)

    raise FileNotFoundError(
        "Could not find tesseract.exe. Add Tesseract to PATH or set "
        "BISAYAON_TESSERACT_CMD."
    )


def _default_model_path() -> Path:
    configured = os.getenv("BISAYAON_SIGNAGE_MODEL")
    if configured:
        return Path(configured).expanduser().resolve()

    backend_dir = Path(__file__).resolve().parents[1]
    return backend_dir / "tessdata" / "ceb_signage_2000.traineddata"


def _locate_english_model(tesseract_exe: str) -> Path | None:
    configured = os.getenv("BISAYAON_ENG_TRAINEDDATA")
    if configured:
        path = Path(configured).expanduser().resolve()
        return path if path.exists() else None

    exe_path = Path(tesseract_exe).resolve()
    for candidate in (
        exe_path.parent / "tessdata" / "eng.traineddata",
        Path(r"C:\Program Files\Tesseract-OCR\tessdata\eng.traineddata"),
        Path(r"C:\Program Files (x86)\Tesseract-OCR\tessdata\eng.traineddata"),
    ):
        if candidate.exists():
            return candidate

    return None


def _prepare_tessdata(
    root: Path,
    custom_model: Path,
    english_model: Path | None,
) -> Path:
    tessdata = root / "tessdata"
    configs = tessdata / "configs"
    configs.mkdir(parents=True, exist_ok=True)

    shutil.copy2(custom_model, tessdata / custom_model.name)
    if english_model is not None:
        shutil.copy2(english_model, tessdata / english_model.name)

    (configs / "tsv").write_text("tessedit_create_tsv 1\n", encoding="utf-8")
    return tessdata


def _run_tesseract_tsv(
    tesseract_exe: str,
    processed: Image.Image,
    tessdata_dir: Path,
    language: str,
    psm: int,
    *,
    timeout_seconds: float | None = None,
    thread_limit: int | None = None,
) -> Tuple[str, List[Tuple[str, float]]]:
    with tempfile.TemporaryDirectory(prefix="bisayaon_runtime_ocr_") as temp_string:
        temp_dir = Path(temp_string)
        image_path = temp_dir / "candidate.png"
        output_base = temp_dir / "ocr_output"
        processed.save(image_path)

        command = [
            tesseract_exe,
            str(image_path),
            str(output_base),
            "--tessdata-dir",
            str(tessdata_dir),
            "-l",
            language,
            "--psm",
            str(psm),
            "tsv",
        ]

        env = None
        if thread_limit is not None:
            env = os.environ.copy()
            env["OMP_THREAD_LIMIT"] = str(thread_limit)
        try:
            result = subprocess.run(
                command,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout_seconds,
                env=env,
            )
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError(
                f"Tesseract timed out after {timeout_seconds}s: language={language}, psm={psm}"
            ) from exc

        if result.returncode != 0:
            raise RuntimeError(
                "Tesseract failed. "
                f"language={language}, psm={psm}\n{result.stderr}"
            )

        tsv_path = output_base.with_suffix(".tsv")
        if not tsv_path.exists():
            raise RuntimeError(f"Tesseract did not create TSV: {tsv_path}")

        return _parse_tsv(
            tsv_path.read_text(encoding="utf-8", errors="replace")
        )


def _add_v4_scores(candidates: List[dict]) -> None:
    for candidate in candidates:
        similarities = []
        for other in candidates:
            if other is candidate:
                continue
            weight = 0.55 if other["pipeline"] == candidate["pipeline"] else 1.0
            similarities.append(
                _normalized_similarity(candidate["text"], other["text"]) * weight
            )
        similarities.sort(reverse=True)
        top = similarities[:3]
        candidate["consensus"] = sum(top) / len(top) if top else 0.0

    for candidate in candidates:
        candidate_tokens = _normalized_tokens(candidate["text"])
        candidate_token_set = set(candidate_tokens)
        support_values = []

        for other in candidates:
            if other is candidate:
                continue
            other_tokens = _normalized_tokens(other["text"])
            if not other_tokens:
                continue
            other_base = max(float(other["quality"]["base_score"]), 0.0)
            if other_base < 0.30:
                continue
            recall = (
                sum(1 for token in other_tokens if token in candidate_token_set)
                / len(other_tokens)
            )
            support_values.append((recall, other_base))

        if support_values:
            numerator = sum(recall * weight for recall, weight in support_values)
            denominator = sum(weight for _, weight in support_values)
            candidate["support_coverage"] = numerator / denominator if denominator else 0.0
        else:
            candidate["support_coverage"] = 0.0

    for candidate in candidates:
        sibling = next(
            (
                other
                for other in candidates
                if (
                    other is not candidate
                    and other["pipeline"] == candidate["pipeline"]
                    and other["psm"] != candidate["psm"]
                )
            ),
            None,
        )

        candidate["truncation_penalty"] = 0.0
        candidate["extra_text_penalty"] = 0.0

        if sibling is not None:
            current_length = len(normalize_text(candidate["text"]))
            sibling_length = len(normalize_text(sibling["text"]))
            sibling_similarity = _normalized_similarity(
                candidate["text"], sibling["text"]
            )
            sibling_base = float(sibling["quality"]["base_score"])
            length_ratio = current_length / max(sibling_length, 1)

            if (
                candidate["psm"] == 11
                and length_ratio < 0.80
                and sibling_similarity > 0.35
                and sibling_base > 0.45
            ):
                candidate["truncation_penalty"] = (
                    (0.80 - length_ratio) * sibling_similarity
                )

            if (
                candidate["psm"] == 11
                and length_ratio > 1.15
                and sibling_similarity > 0.30
            ):
                candidate["extra_text_penalty"] = (
                    (length_ratio - 1.15)
                    * (1.0 - candidate["quality"]["alpha_ratio"])
                    * sibling_similarity
                )

    for candidate in candidates:
        quality = candidate["quality"]
        token_count = int(quality["token_count"])
        char_count = int(quality["char_count"])
        long_token_penalty = min(max(token_count - 45, 0) / 120.0, 0.25)
        long_char_penalty = min(max(char_count - 350, 0) / 900.0, 0.20)

        score = (
            0.05 * quality["confidence"]
            + 0.15 * quality["high_conf_ratio"]
            + 0.10 * quality["alpha_ratio"]
            + 0.15 * quality["word_quality"]
            + 0.05 * quality["amount_score"]
            + 0.03 * candidate["consensus"]
            + 0.08 * candidate["support_coverage"]
        )

        score -= (
            0.25 * quality["single_char_ratio"]
            + 0.08 * quality["weird_ratio"]
            + 0.30 * long_token_penalty
            + 0.18 * long_char_penalty
            + 0.30 * candidate["truncation_penalty"]
            + 0.25 * candidate["extra_text_penalty"]
        )

        candidate["selector_score"] = score


def _add_rescue_psm7_penalty(candidates: List[dict]) -> None:
    by_group: Dict[str, Dict[int, dict]] = {}
    for candidate in candidates:
        by_group.setdefault(candidate["pipeline"], {})[candidate["psm"]] = candidate

    for candidate in candidates:
        candidate["psm7_fragment_penalty"] = 0.0
        if candidate["psm"] != 7:
            continue

        sibling = by_group.get(candidate["pipeline"], {}).get(6)
        if sibling is None:
            continue

        current = normalize_text(candidate["text"])
        other = normalize_text(sibling["text"])
        if not current or not other:
            continue

        current_tokens = set(current.upper().split())
        other_tokens = set(other.upper().split())
        token_overlap = len(current_tokens & other_tokens) / max(len(current_tokens), 1)
        length_ratio = len(current) / max(len(other), 1)

        if (
            length_ratio < 0.72
            and token_overlap > 0.35
            and sibling["quality"]["base_score"] > 0.40
        ):
            penalty = (0.72 - length_ratio) * token_overlap * 0.40
            candidate["psm7_fragment_penalty"] = penalty
            candidate["selector_score"] -= penalty


def _add_selector_v2_scores(candidates: List[dict]) -> None:
    unique_predictions: Dict[str, List[str]] = {}

    for candidate in candidates:
        row_tokens = _normalized_tokens(candidate["text"])
        key = " ".join(row_tokens)
        if key:
            unique_predictions[key] = row_tokens

    token_frequency = Counter()
    for row_tokens in unique_predictions.values():
        for token in set(row_tokens):
            token_frequency[token] += 1

    for candidate in candidates:
        row_tokens = _normalized_tokens(candidate["text"])
        supported = sum(
            len(token)
            for token in row_tokens
            if len(token) >= 3 and token_frequency[token] >= 2
        )
        unsupported = sum(
            len(token)
            for token in row_tokens
            if len(token) >= 3 and token_frequency[token] < 2
        )
        mixed_penalty = 0.030 if candidate["language_label"] == "custom+eng" else 0.0

        candidate["supported_long_chars"] = supported
        candidate["unsupported_long_chars"] = unsupported
        candidate["selector_v2_score"] = (
            float(candidate["selector_score"])
            + 0.004 * min(supported, 40)
            - 0.004 * min(unsupported, 30)
            - mixed_penalty
        )


def _load_image(image: Image.Image | bytes | bytearray | str | Path) -> Image.Image:
    if isinstance(image, Image.Image):
        return image.convert("RGB")

    if isinstance(image, (bytes, bytearray)):
        from io import BytesIO

        with Image.open(BytesIO(image)) as opened:
            return opened.convert("RGB")

    with Image.open(Path(image)) as opened:
        return opened.convert("RGB")


def extract_signage_text(
    image: Image.Image | bytes | bytearray | str | Path,
    *,
    model_path: str | Path | None = None,
    tesseract_cmd: str | None = None,
    max_workers: int | None = None,
    include_debug_candidates: bool = False,
) -> SignageOCRResult | tuple[SignageOCRResult, List[dict]]:
    """
    Run the frozen bisayaON signage OCR runtime pipeline on ONE image.

    This function contains no ground-truth evaluation and no CSV replay.
    It generates OCR candidates from the uploaded image, scores them using
    the frozen Selector V2 rule, and returns one selected transcription.
    """
    rgb = _load_image(image)
    custom_model = Path(model_path).expanduser().resolve() if model_path else _default_model_path()

    if not custom_model.exists():
        raise FileNotFoundError(
            "Signage model not found. Expected:\n"
            f"{custom_model}\n"
            "Copy ceb_signage_2000.traineddata into backend/tessdata or set "
            "BISAYAON_SIGNAGE_MODEL."
        )

    tesseract_exe = _find_tesseract(tesseract_cmd)
    english_model = _locate_english_model(tesseract_exe)

    old_img = preprocess_image(rgb.copy())
    v1_img, v1_status = preprocess_signage_image_with_status(rgb.copy())
    v2_img, v2_status = preprocess_signage_image_v2_with_status(rgb.copy())
    v3_img, v3_status = preprocess_signage_image_v3_with_status(rgb.copy())

    source_images = {
        "old": (old_img, "full_image"),
        "v1": (v1_img, "roi" if v1_status else "fallback"),
        "v2": (v2_img, str(v2_status)),
        "v3": (v3_img, str(v3_status)),
    }

    prepared: List[dict] = []

    for base_pipeline, (processed, status) in source_images.items():
        for treatment in TREATMENTS:
            treated = _apply_treatment(processed, treatment)
            digest = _image_digest(treated)

            language_variants = [(custom_model.stem, "custom")]
            if english_model is not None and treatment in MIXED_LANGUAGE_TREATMENTS:
                language_variants.append((f"{custom_model.stem}+eng", "custom+eng"))

            for language, language_label in language_variants:
                for psm in PSM_OPTIONS:
                    prepared.append(
                        {
                            "base_pipeline": base_pipeline,
                            "pipeline": f"{base_pipeline}|{treatment}|{language_label}",
                            "treatment": treatment,
                            "language": language,
                            "language_label": language_label,
                            "psm": psm,
                            "status": status,
                            "image": treated,
                            "digest": digest,
                        }
                    )

    # Deduplicate exact image/language/PSM jobs before invoking Tesseract.
    unique_jobs: Dict[tuple, dict] = {}
    for candidate in prepared:
        key = (candidate["digest"], candidate["language"], candidate["psm"])
        unique_jobs.setdefault(key, candidate)

    configured_workers = max_workers or int(os.getenv("BISAYAON_OCR_WORKERS", "4"))
    workers = max(1, min(configured_workers, len(unique_jobs)))

    with tempfile.TemporaryDirectory(prefix="bisayaon_runtime_tessdata_") as temp_string:
        tessdata_dir = _prepare_tessdata(
            Path(temp_string),
            custom_model,
            english_model,
        )

        ocr_results: Dict[tuple, Tuple[str, List[Tuple[str, float]]]] = {}

        with ThreadPoolExecutor(max_workers=workers) as executor:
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
                ocr_results[key] = future.result()

    candidates: List[dict] = []
    for item in prepared:
        key = (item["digest"], item["language"], item["psm"])
        text, words = ocr_results[key]
        candidate = {
            key_name: value
            for key_name, value in item.items()
            if key_name not in {"image", "digest"}
        }
        candidate["text"] = text
        candidate["words"] = words
        candidate["quality"] = _candidate_quality(text, words)
        candidates.append(candidate)

    _add_v4_scores(candidates)
    _add_rescue_psm7_penalty(candidates)
    _add_selector_v2_scores(candidates)

    selected = max(candidates, key=lambda item: item["selector_v2_score"])

    result = SignageOCRResult(
        text=normalize_text(selected["text"]),
        selector_score=round(float(selected["selector_v2_score"]), 6),
        pipeline=selected["base_pipeline"],
        treatment=selected["treatment"],
        psm=int(selected["psm"]),
        language=selected["language_label"],
        localization_status=selected["status"],
        candidate_count=len(candidates),
        unique_ocr_jobs=len(unique_jobs),
        mixed_english_available=english_model is not None,
    )

    if include_debug_candidates:
        debug = sorted(
            [
                {
                    "text": candidate["text"],
                    "pipeline": candidate["base_pipeline"],
                    "treatment": candidate["treatment"],
                    "psm": candidate["psm"],
                    "language": candidate["language_label"],
                    "status": candidate["status"],
                    "selector_score": round(float(candidate["selector_score"]), 6),
                    "selector_v2_score": round(float(candidate["selector_v2_score"]), 6),
                }
                for candidate in candidates
            ],
            key=lambda item: item["selector_v2_score"],
            reverse=True,
        )
        return result, debug

    return result

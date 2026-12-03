from __future__ import annotations

import argparse
import shutil
import tempfile
import time
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

from .signage_ocr_pipeline import (
    _candidate_quality,
    _default_model_path,
    _find_tesseract,
    _locate_english_model,
    _prepare_tessdata,
    _run_tesseract_tsv,
    normalize_text,
)
from .signage_localizer_v1 import preprocess_signage_image_with_status
from .signage_localizer_v2 import preprocess_signage_image_v2_with_status
from .signage_localizer_v3 import preprocess_signage_image_v3_with_status


def _to_gray(image: Image.Image) -> np.ndarray:
    return np.asarray(image.convert("L"), dtype=np.uint8)


def _component_count(binary: np.ndarray) -> int:
    # Count medium-sized connected components. Text tends to produce several;
    # arrows/icons tend to produce only one or two huge components.
    count, _, stats, _ = cv2.connectedComponentsWithStats(
        binary,
        connectivity=8,
    )

    h, w = binary.shape[:2]
    total = h * w
    useful = 0

    for i in range(1, count):
        x, y, cw, ch, area = stats[i]

        if area < max(8, total * 0.00002):
            continue

        if area > total * 0.18:
            continue

        if ch < max(4, h * 0.08):
            continue

        if ch > h * 0.95:
            continue

        useful += 1

    return useful


def detect_text_bands(
    image: Image.Image,
    *,
    max_bands: int = 3,
) -> list[tuple[Image.Image, dict]]:
    """
    Find broad horizontal text-like regions inside an already localized sign.

    This is not tied to a fixed top/middle/bottom position. It scores candidate
    bands using horizontal extent plus the number of letter-like connected
    components, so simple arrows/icons are less likely to win.
    """
    gray = _to_gray(image)
    h, w = gray.shape[:2]

    if h < 40 or w < 80:
        return []

    # Normalize local contrast.
    clahe = cv2.createCLAHE(
        clipLimit=2.0,
        tileGridSize=(8, 8),
    )
    enhanced = clahe.apply(gray)

    # Detect both light-on-dark and dark-on-light text.
    candidates = []

    for invert in (False, True):
        working = enhanced

        if invert:
            working = cv2.bitwise_not(working)

        # Horizontal gradient emphasizes vertical character strokes while
        # suppressing large flat regions.
        grad_x = cv2.Sobel(
            working,
            cv2.CV_32F,
            1,
            0,
            ksize=3,
        )
        grad_x = cv2.convertScaleAbs(grad_x)

        _, binary = cv2.threshold(
            grad_x,
            0,
            255,
            cv2.THRESH_BINARY | cv2.THRESH_OTSU,
        )

        close_kernel = cv2.getStructuringElement(
            cv2.MORPH_RECT,
            (
                max(9, int(w * 0.025)),
                max(2, int(h * 0.008)),
            ),
        )

        grouped = cv2.morphologyEx(
            binary,
            cv2.MORPH_CLOSE,
            close_kernel,
            iterations=1,
        )

        contours, _ = cv2.findContours(
            grouped,
            cv2.RETR_EXTERNAL,
            cv2.CHAIN_APPROX_SIMPLE,
        )

        for contour in contours:
            x, y, bw, bh = cv2.boundingRect(contour)

            width_ratio = bw / w
            height_ratio = bh / h
            aspect = bw / max(bh, 1)

            if width_ratio < 0.18:
                continue

            if not (0.045 <= height_ratio <= 0.38):
                continue

            if aspect < 1.8:
                continue

            # Expand around the detected text row.
            pad_x = int(bw * 0.08)
            pad_y = int(bh * 0.45)

            x0 = max(0, x - pad_x)
            y0 = max(0, y - pad_y)
            x1 = min(w, x + bw + pad_x)
            y1 = min(h, y + bh + pad_y)

            crop_gray = gray[y0:y1, x0:x1]

            # Component analysis on an actual binary version of the crop.
            _, crop_binary = cv2.threshold(
                crop_gray,
                0,
                255,
                cv2.THRESH_BINARY_INV | cv2.THRESH_OTSU,
            )

            comps = _component_count(crop_binary)

            if comps < 3:
                continue

            crop_w = x1 - x0
            crop_h = y1 - y0

            score = (
                (crop_w / w) * 0.55
                + min(comps / 12.0, 1.0) * 0.35
                + min((crop_w / max(crop_h, 1)) / 8.0, 1.0) * 0.10
            )

            candidates.append(
                {
                    "box": (x0, y0, x1, y1),
                    "score": score,
                    "components": comps,
                }
            )

    # Deduplicate heavily overlapping boxes.
    candidates.sort(
        key=lambda item: item["score"],
        reverse=True,
    )

    selected = []

    for item in candidates:
        x0, y0, x1, y1 = item["box"]
        area = max((x1 - x0) * (y1 - y0), 1)

        duplicate = False

        for other in selected:
            ox0, oy0, ox1, oy1 = other["box"]

            ix0 = max(x0, ox0)
            iy0 = max(y0, oy0)
            ix1 = min(x1, ox1)
            iy1 = min(y1, oy1)

            intersection = max(0, ix1 - ix0) * max(0, iy1 - iy0)

            if intersection / area > 0.75:
                duplicate = True
                break

        if duplicate:
            continue

        selected.append(item)

        if len(selected) >= max_bands:
            break

    output = []

    for item in selected:
        x0, y0, x1, y1 = item["box"]
        crop = Image.fromarray(
            gray[y0:y1, x0:x1]
        )

        output.append(
            (
                crop,
                item,
            )
        )

    return output


def main():
    parser = argparse.ArgumentParser(
        description=(
            "Diagnostic text-band rescue test for bisayaON signage OCR."
        )
    )

    parser.add_argument(
        "--image",
        required=True,
    )

    parser.add_argument(
        "--model",
    )

    args = parser.parse_args()

    image_path = Path(args.image).expanduser().resolve()

    if not image_path.exists():
        raise FileNotFoundError(
            f"Image not found: {image_path}"
        )

    model_path = (
        Path(args.model).expanduser().resolve()
        if args.model
        else _default_model_path()
    )

    tesseract = _find_tesseract(None)
    english = _locate_english_model(tesseract)

    preview_dir = (
        Path(__file__).resolve().parent
        / "text_band_previews"
        / image_path.stem
    )

    if preview_dir.exists():
        shutil.rmtree(preview_dir)

    preview_dir.mkdir(
        parents=True,
        exist_ok=True,
    )

    with Image.open(image_path) as source:
        rgb = source.convert("RGB")

        v1_img, v1_status = preprocess_signage_image_with_status(
            rgb.copy()
        )

        v2_img, v2_status = preprocess_signage_image_v2_with_status(
            rgb.copy()
        )

        v3_img, v3_status = preprocess_signage_image_v3_with_status(
            rgb.copy()
        )

    localized = {
        "v1": (v1_img, str(v1_status)),
        "v2": (v2_img, str(v2_status)),
        "v3": (v3_img, str(v3_status)),
    }

    prepared = []

    for pipeline, (image, status) in localized.items():
        bands = detect_text_bands(
            image,
            max_bands=3,
        )

        for index, (band, meta) in enumerate(
            bands,
            start=1,
        ):
            preview = (
                preview_dir
                / f"{pipeline}_band_{index}.png"
            )

            band.save(preview)

            prepared.append(
                {
                    "pipeline": pipeline,
                    "status": status,
                    "band": index,
                    "image": band,
                    "meta": meta,
                    "preview": preview,
                }
            )

    print("=" * 96)
    print("bisayaON TEXT-BAND RESCUE — DIAGNOSTIC")
    print("=" * 96)
    print(f"Image:    {image_path}")
    print(f"Model:    {model_path}")
    print(f"Bands:    {len(prepared)}")
    print(f"Previews: {preview_dir}")
    print()

    if not prepared:
        print("No plausible text bands were detected.")
        return

    started = time.perf_counter()

    with tempfile.TemporaryDirectory(
        prefix="bisayaon_textband_"
    ) as temp:
        tessdata = _prepare_tessdata(
            Path(temp),
            model_path,
            english,
        )

        rows = []

        for item in prepared:
            languages = [
                (model_path.stem, "custom"),
            ]

            if english is not None:
                languages.append(
                    (
                        f"{model_path.stem}+eng",
                        "custom+eng",
                    )
                )

            for language, label in languages:
                # Text bands are intended as line-oriented rescue candidates.
                for psm in (7, 11):
                    text, words = _run_tesseract_tsv(
                        tesseract,
                        item["image"],
                        tessdata,
                        language,
                        psm,
                    )

                    quality = _candidate_quality(
                        text,
                        words,
                    )

                    rows.append(
                        {
                            "pipeline": item["pipeline"],
                            "band": item["band"],
                            "psm": psm,
                            "language": label,
                            "text": normalize_text(text),
                            "confidence": (
                                quality["confidence"] * 100
                            ),
                            "base_score": quality["base_score"],
                            "preview": item["preview"],
                        }
                    )

    elapsed = time.perf_counter() - started

    rows.sort(
        key=lambda row: (
            row["base_score"],
            row["confidence"],
        ),
        reverse=True,
    )

    print(f"Elapsed OCR time: {elapsed:.2f} seconds")
    print()
    print("TOP TEXT-BAND OCR CANDIDATES")
    print("-" * 96)

    for row in rows[:12]:
        print(
            f"{row['pipeline'].upper()} band={row['band']} "
            f"P{row['psm']} {row['language']:<10} "
            f"conf={row['confidence']:6.2f}% "
            f"score={row['base_score']:.3f}"
        )
        print(f"  {row['text']}")
        print(f"  preview: {row['preview']}")
        print()

    print("=" * 96)


if __name__ == "__main__":
    main()

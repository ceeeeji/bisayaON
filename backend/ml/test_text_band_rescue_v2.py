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


def _merge_segments(
    segments: list[tuple[int, int]],
    *,
    max_gap: int,
) -> list[tuple[int, int]]:
    if not segments:
        return []

    merged = [segments[0]]

    for start, end in segments[1:]:
        prev_start, prev_end = merged[-1]

        if start - prev_end <= max_gap:
            merged[-1] = (
                prev_start,
                max(prev_end, end),
            )
        else:
            merged.append((start, end))

    return merged


def detect_row_projection_bands(
    image: Image.Image,
    *,
    max_bands: int = 3,
) -> list[tuple[Image.Image, dict]]:
    """
    Detect broad horizontal text bands by vertical-edge density.

    Text produces many vertical strokes. Large arrows/icons may create strong
    edges too, but usually across fewer rows/columns than a line of letters.

    This method is deliberately tolerant of:
      - moire from photographing a screen
      - glare
      - broken character contours
      - perspective-corrected crops
    """
    gray = _to_gray(image)
    h, w = gray.shape[:2]

    if h < 50 or w < 100:
        return []

    clahe = cv2.createCLAHE(
        clipLimit=2.0,
        tileGridSize=(8, 8),
    )
    enhanced = clahe.apply(gray)

    grad_x = cv2.Sobel(
        enhanced,
        cv2.CV_32F,
        1,
        0,
        ksize=3,
    )

    edge = np.abs(grad_x)

    # Average vertical-stroke energy per row.
    row_energy = edge.mean(axis=1)

    smooth_window = max(
        15,
        int(round(h * 0.022)),
    )

    if smooth_window % 2 == 0:
        smooth_window += 1

    kernel = (
        np.ones(
            smooth_window,
            dtype=np.float32,
        )
        / smooth_window
    )

    smoothed = np.convolve(
        row_energy,
        kernel,
        mode="same",
    )

    # Use two permissive thresholds and combine candidate runs.
    raw_segments: list[tuple[int, int]] = []

    for percentile in (68, 74):
        threshold = float(
            np.percentile(
                smoothed,
                percentile,
            )
        )

        mask = smoothed >= threshold

        start = None

        for row, active in enumerate(mask):
            if active and start is None:
                start = row

            if start is not None and (
                not active
                or row == h - 1
            ):
                end = (
                    row - 1
                    if not active
                    else row
                )

                if (
                    end - start + 1
                    >= max(
                        8,
                        int(h * 0.025),
                    )
                ):
                    raw_segments.append(
                        (start, end)
                    )

                start = None

    if not raw_segments:
        return []

    # Remove exact duplicates and merge close row runs.
    raw_segments = sorted(
        set(raw_segments)
    )

    merged = _merge_segments(
        raw_segments,
        max_gap=max(
            8,
            int(h * 0.035),
        ),
    )

    candidates = []

    for y0, y1 in merged:
        band_height = y1 - y0 + 1
        height_ratio = band_height / h

        # Broad enough for a line of text, but reject nearly whole-image runs.
        if not (
            0.035
            <= height_ratio
            <= 0.42
        ):
            continue

        pad_y = max(
            8,
            int(
                band_height * 0.35
            ),
        )

        crop_y0 = max(
            0,
            y0 - pad_y,
        )

        crop_y1 = min(
            h,
            y1 + pad_y + 1,
        )

        band = gray[
            crop_y0:crop_y1,
            :
        ]

        # Column edge energy lets us trim only completely inactive margins.
        band_grad = np.abs(
            cv2.Sobel(
                band,
                cv2.CV_32F,
                1,
                0,
                ksize=3,
            )
        )

        col_energy = (
            band_grad.mean(axis=0)
        )

        col_smooth_window = max(
            9,
            int(w * 0.008),
        )

        if col_smooth_window % 2 == 0:
            col_smooth_window += 1

        col_kernel = (
            np.ones(
                col_smooth_window,
                dtype=np.float32,
            )
            / col_smooth_window
        )

        col_smoothed = np.convolve(
            col_energy,
            col_kernel,
            mode="same",
        )

        col_threshold = float(
            np.percentile(
                col_smoothed,
                52,
            )
        )

        active_cols = np.where(
            col_smoothed
            >= col_threshold
        )[0]

        if active_cols.size:
            x0 = int(
                active_cols.min()
            )

            x1 = int(
                active_cols.max()
            ) + 1

            x_pad = max(
                15,
                int(
                    (x1 - x0)
                    * 0.06
                ),
            )

            x0 = max(
                0,
                x0 - x_pad,
            )

            x1 = min(
                w,
                x1 + x_pad,
            )
        else:
            x0 = 0
            x1 = w

        # Never let trimming become too aggressive.
        if (
            x1 - x0
            < w * 0.45
        ):
            x0 = 0
            x1 = w

        cropped_band = gray[
            crop_y0:crop_y1,
            x0:x1,
        ]

        mean_energy = float(
            smoothed[
                max(0, y0):
                min(h, y1 + 1)
            ].mean()
        )

        score = (
            mean_energy
            * (
                (x1 - x0)
                / max(w, 1)
            )
        )

        candidates.append(
            {
                "image": Image.fromarray(
                    cropped_band
                ),
                "box": (
                    x0,
                    crop_y0,
                    x1,
                    crop_y1,
                ),
                "score": score,
                "mean_row_energy": (
                    mean_energy
                ),
            }
        )

    candidates.sort(
        key=lambda item: item["score"],
        reverse=True,
    )

    output = []

    for item in candidates[
        :max_bands
    ]:
        output.append(
            (
                item["image"],
                {
                    "box": item["box"],
                    "score": item["score"],
                    "mean_row_energy": (
                        item[
                            "mean_row_energy"
                        ]
                    ),
                },
            )
        )

    return output


def main():
    parser = argparse.ArgumentParser(
        description=(
            "Row-projection text-band rescue diagnostic "
            "for bisayaON signage OCR."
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

    image_path = (
        Path(args.image)
        .expanduser()
        .resolve()
    )

    if not image_path.exists():
        raise FileNotFoundError(
            f"Image not found: {image_path}"
        )

    model_path = (
        Path(args.model)
        .expanduser()
        .resolve()
        if args.model
        else _default_model_path()
    )

    tesseract = (
        _find_tesseract(None)
    )

    english = (
        _locate_english_model(
            tesseract
        )
    )

    preview_dir = (
        Path(__file__)
        .resolve()
        .parent
        / "text_band_previews_v2"
        / image_path.stem
    )

    if preview_dir.exists():
        shutil.rmtree(
            preview_dir
        )

    preview_dir.mkdir(
        parents=True,
        exist_ok=True,
    )

    with Image.open(
        image_path
    ) as source:
        rgb = source.convert(
            "RGB"
        )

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

    localized = {
        "v1": (
            v1_img,
            str(v1_status),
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

    prepared = []

    for pipeline, (
        image,
        status,
    ) in localized.items():
        bands = (
            detect_row_projection_bands(
                image,
                max_bands=3,
            )
        )

        for index, (
            band,
            meta,
        ) in enumerate(
            bands,
            start=1,
        ):
            preview = (
                preview_dir
                / (
                    f"{pipeline}"
                    f"_band_{index}.png"
                )
            )

            band.save(
                preview
            )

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

    print(
        "=" * 100
    )

    print(
        "bisayaON ROW-PROJECTION TEXT-BAND RESCUE — DIAGNOSTIC V2"
    )

    print(
        "=" * 100
    )

    print(
        f"Image:    {image_path}"
    )

    print(
        f"Model:    {model_path}"
    )

    print(
        f"Bands:    {len(prepared)}"
    )

    print(
        f"Previews: {preview_dir}"
    )

    print()

    if not prepared:
        print(
            "No row-projection text bands were detected."
        )

        return

    started = (
        time.perf_counter()
    )

    with tempfile.TemporaryDirectory(
        prefix=(
            "bisayaon_textband_v2_"
        )
    ) as temp:
        tessdata = (
            _prepare_tessdata(
                Path(temp),
                model_path,
                english,
            )
        )

        rows = []

        for item in prepared:
            languages = [
                (
                    model_path.stem,
                    "custom",
                ),
            ]

            if english is not None:
                languages.append(
                    (
                        (
                            f"{model_path.stem}"
                            "+eng"
                        ),
                        "custom+eng",
                    )
                )

            for language, label in languages:
                for psm in (
                    6,
                    7,
                    11,
                ):
                    text, words = (
                        _run_tesseract_tsv(
                            tesseract,
                            item["image"],
                            tessdata,
                            language,
                            psm,
                        )
                    )

                    quality = (
                        _candidate_quality(
                            text,
                            words,
                        )
                    )

                    rows.append(
                        {
                            "pipeline": item[
                                "pipeline"
                            ],
                            "band": item[
                                "band"
                            ],
                            "psm": psm,
                            "language": label,
                            "text": normalize_text(
                                text
                            ),
                            "confidence": (
                                quality[
                                    "confidence"
                                ]
                                * 100
                            ),
                            "base_score": (
                                quality[
                                    "base_score"
                                ]
                            ),
                            "box": item[
                                "meta"
                            ]["box"],
                            "preview": item[
                                "preview"
                            ],
                        }
                    )

    elapsed = (
        time.perf_counter()
        - started
    )

    rows.sort(
        key=lambda row: (
            row["base_score"],
            row["confidence"],
        ),
        reverse=True,
    )

    print(
        f"Elapsed OCR time: {elapsed:.2f} seconds"
    )

    print()

    print(
        "TOP TEXT-BAND OCR CANDIDATES"
    )

    print(
        "-" * 100
    )

    for row in rows[:15]:
        print(
            f"{row['pipeline'].upper()} "
            f"band={row['band']} "
            f"P{row['psm']} "
            f"{row['language']:<10} "
            f"conf={row['confidence']:6.2f}% "
            f"score={row['base_score']:.3f}"
        )

        print(
            f"  box: {row['box']}"
        )

        print(
            f"  {row['text']}"
        )

        print(
            f"  preview: {row['preview']}"
        )

        print()

    print(
        "=" * 100
    )


if __name__ == "__main__":
    main()

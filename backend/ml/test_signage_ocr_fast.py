from __future__ import annotations

import argparse
import time
from pathlib import Path

from .signage_ocr_pipeline_fast import (
    FAST_ACCEPT_SCORE,
    extract_signage_text_fast,
)


def main():
    parser = argparse.ArgumentParser(
        description=(
            "Smoke-test the low-latency bisayaON signage OCR runtime "
            "on one image."
        )
    )

    parser.add_argument(
        "--image",
        required=True,
    )

    parser.add_argument(
        "--model",
    )

    parser.add_argument(
        "--workers",
        type=int,
        default=8,
    )

    parser.add_argument(
        "--fast-threshold",
        type=float,
        default=FAST_ACCEPT_SCORE,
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

    started = (
        time.perf_counter()
    )

    result = (
        extract_signage_text_fast(
            image_path,
            model_path=args.model,
            max_workers=args.workers,
            fast_accept_score=(
                args.fast_threshold
            ),
        )
    )

    elapsed = (
        time.perf_counter()
        - started
    )

    print("=" * 92)
    print(
        "bisayaON SIGNAGE OCR — LOW-LATENCY RUNTIME TEST"
    )
    print("=" * 92)
    print(
        f"Image:              {image_path}"
    )
    print(
        f"Elapsed:            {elapsed:.2f} seconds"
    )
    print(
        f"Stage used:         {result.stage}"
    )
    print(
        f"Fast threshold:     {args.fast_threshold:.2f}"
    )
    print(
        f"Fast score:         {result.fast_score:.6f}"
    )
    print(
        f"Fast candidates:    {result.fast_candidate_count}"
    )
    print(
        f"Fast OCR jobs:      {result.fast_unique_ocr_jobs}"
    )
    print(
        f"Total candidates:   {result.candidate_count}"
    )
    print(
        f"Total OCR jobs:     {result.unique_ocr_jobs}"
    )
    print(
        f"Pipeline:           {result.pipeline}"
    )
    print(
        f"Treatment:          {result.treatment}"
    )
    print(
        f"PSM:                {result.psm}"
    )
    print(
        f"Language:           {result.language}"
    )
    print(
        f"Localization:       {result.localization_status}"
    )
    print(
        f"Selector V2 score:  {result.selector_score:.6f}"
    )
    print(
        f"English available:  {result.mixed_english_available}"
    )
    print()
    print(
        "FINAL OCR TEXT"
    )
    print("-" * 92)
    print(
        result.text
    )
    print("=" * 92)


if __name__ == "__main__":
    main()

from __future__ import annotations

import argparse
import time
from pathlib import Path

from .signage_ocr_pipeline import extract_signage_text


def main():
    parser = argparse.ArgumentParser(
        description="Smoke-test the frozen bisayaON signage OCR runtime on one image."
    )
    parser.add_argument("--image", required=True)
    parser.add_argument("--model")
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()

    image_path = Path(args.image).expanduser().resolve()

    if not image_path.exists():
        raise FileNotFoundError(f"Image not found: {image_path}")

    started = time.perf_counter()
    result = extract_signage_text(
        image_path,
        model_path=args.model,
        max_workers=args.workers,
    )
    elapsed = time.perf_counter() - started

    print("=" * 88)
    print("bisayaON SIGNAGE OCR RUNTIME — ONE-IMAGE SMOKE TEST")
    print("=" * 88)
    print(f"Image:              {image_path}")
    print(f"Elapsed:            {elapsed:.2f} seconds")
    print(f"Candidates:         {result.candidate_count}")
    print(f"Unique OCR jobs:    {result.unique_ocr_jobs}")
    print(f"Pipeline:           {result.pipeline}")
    print(f"Treatment:          {result.treatment}")
    print(f"PSM:                {result.psm}")
    print(f"Language:           {result.language}")
    print(f"Localization:       {result.localization_status}")
    print(f"Selector V2 score:  {result.selector_score:.6f}")
    print(f"English available:  {result.mixed_english_available}")
    print()
    print("FINAL OCR TEXT")
    print("-" * 88)
    print(result.text)
    print("=" * 88)


if __name__ == "__main__":
    main()

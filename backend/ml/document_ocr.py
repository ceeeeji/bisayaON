"""Interim full-image document OCR using the existing combined Cebuano model.

This is not the separately fine-tuned document checkpoint. Keep it independent
of signage localization and selection until a document model is validated.
"""
from io import BytesIO
from pathlib import Path
import subprocess
import os

from PIL import Image

from .preprocessing import preprocess_image
from .signage_ocr_pipeline import _find_tesseract


TESSDATA_DIR = Path(__file__).resolve().parent / "tessdata"
LANGUAGE = "ceb_sign_doc"
OCR_TIMEOUT_SECONDS = 90


def extract_document_text(image_bytes: bytes) -> str:
    model_path = TESSDATA_DIR / f"{LANGUAGE}.traineddata"
    if not model_path.is_file():
        raise FileNotFoundError("Combined document OCR model not found.")

    executable = _find_tesseract()

    # Reuse the original preprocessing operations and PSM 6 from the
    # previous backend, but preserve full-page text and line breaks.
    with Image.open(BytesIO(image_bytes)) as image:
        image.load()
        with preprocess_image(image) as processed:
            with BytesIO() as buffer:
                processed.save(buffer, format="PNG")
                prepared_bytes = buffer.getvalue()

    # Use explicit argv entries (no shell or global TESSDATA_PREFIX change).
    # This also handles Windows paths containing spaces without nested quotes.
    try:
        result = subprocess.run(
            [
                executable, "stdin", "stdout",
                "--tessdata-dir", str(TESSDATA_DIR),
                "-l", LANGUAGE, "--psm", "6",
            ],
            input=prepared_bytes,
            capture_output=True,
            timeout=OCR_TIMEOUT_SECONDS,
            env={**os.environ, "OMP_THREAD_LIMIT": "1"},
            check=True,
        )
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError("Document OCR failed.") from exc
    except FileNotFoundError:
        raise
    except OSError as exc:
        raise RuntimeError("Document OCR could not be started.") from exc

    return result.stdout.decode("utf-8", errors="replace").strip()

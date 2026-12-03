from asyncio import to_thread
import logging
from threading import Lock
from time import perf_counter
from datetime import datetime
from io import BytesIO
from pathlib import Path
from typing import Literal
from uuid import uuid4

from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    HTTPException,
    Response,
    UploadFile,
    status,
)
from fastapi.responses import FileResponse
from PIL import Image, UnidentifiedImageError
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from database import get_db
from ml.document_ocr import extract_document_text
from ml.signage_ocr_pipeline_fast import extract_signage_text_fast
from models import DocumentRecord, User
from security import get_current_user


router = APIRouter(
    prefix="/api/documents",
    tags=["documents"],
)


BACKEND_DIR = Path(__file__).resolve().parent


IMAGE_STORAGE_DIR = (
    BACKEND_DIR
    / "storage"
    / "document_images"
)

MAX_UPLOAD_BYTES = 10 * 1024 * 1024  # 10 MB
MAX_IMAGE_PIXELS = 40_000_000
OCR_MAX_WORKERS = 4
# API-only signage limits; document and offline OCR are unchanged.
SIGNAGE_MAX_INPUT_SIDE = 2048
SIGNAGE_MAX_CANDIDATE_SIDE = 2400
_OCR_LOCK = Lock()
_OCR_LOG = logging.getLogger("uvicorn.error")
ScanType = Literal["signage", "document"]

ALLOWED_IMAGE_FORMATS = {
    "JPEG": {
        "extension": ".jpg",
        "mime_type": "image/jpeg",
    },
    "PNG": {
        "extension": ".png",
        "mime_type": "image/png",
    },
    "WEBP": {
        "extension": ".webp",
        "mime_type": "image/webp",
    },
}



class DocumentResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    owner_user_id: int
    scan_type: ScanType | None

    original_ocr_text: str
    edited_ocr_text: str

    image_stored: bool
    original_filename: str | None
    image_mime_type: str | None

    created_at: datetime
    updated_at: datetime


class DocumentUpdateRequest(BaseModel):
    edited_ocr_text: str = Field(
        max_length=100_000,
    )


def _get_owned_document(
    document_id: int,
    current_user: User,
    db: Session,
) -> DocumentRecord:
    document = db.scalar(
        select(DocumentRecord).where(
            DocumentRecord.id == document_id,
            DocumentRecord.owner_user_id == current_user.id,
        )
    )

    if document is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Document not found.",
        )

    return document


def _detect_image_metadata(
    image: Image.Image,
) -> tuple[str, str]:
    image_format = image.format

    if image_format not in ALLOWED_IMAGE_FORMATS:
        raise HTTPException(
            status_code=status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            detail=(
                "Unsupported image format. "
                "Please upload a JPEG, PNG, or WebP image."
            ),
        )

    metadata = ALLOWED_IMAGE_FORMATS[image_format]

    return (
        metadata["extension"],
        metadata["mime_type"],
    )


def _save_original_image(
    *,
    image_bytes: bytes,
    owner_user_id: int,
    extension: str,
) -> str:
    user_directory = (
        IMAGE_STORAGE_DIR
        / f"user_{owner_user_id}"
    )

    user_directory.mkdir(
        parents=True,
        exist_ok=True,
    )

    filename = f"{uuid4().hex}{extension}"

    absolute_path = (
        user_directory
        / filename
    )

    absolute_path.write_bytes(image_bytes)

    relative_path = absolute_path.relative_to(
        BACKEND_DIR
    )

    return relative_path.as_posix()


def _resolve_stored_image_path(
    relative_path: str,
) -> Path:
    storage_root = IMAGE_STORAGE_DIR.resolve()

    absolute_path = (
        BACKEND_DIR
        / relative_path
    ).resolve()

    if not absolute_path.is_relative_to(storage_root):
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Stored image path is invalid.",
        )

    return absolute_path


class OCRBusyError(RuntimeError):
    pass


def _extract_text_guarded(image_bytes: bytes, scan_type: ScanType) -> str:
    # The worker owns the lock until OCR really finishes, even if the client
    # disconnects or the awaiting coroutine is cancelled.
    if not _OCR_LOCK.acquire(blocking=False):
        raise OCRBusyError("Another OCR request is still processing.")
    started = perf_counter()
    try:
        with Image.open(BytesIO(image_bytes)) as image:
            width, height = image.size
        _OCR_LOG.info("OCR start: type=%s size=%sx%s bytes=%s", scan_type,
                      width, height, len(image_bytes))
        if scan_type == "document":
            return extract_document_text(image_bytes).strip()
        result = extract_signage_text_fast(
            image_bytes,
            max_workers=OCR_MAX_WORKERS,
            max_input_side=SIGNAGE_MAX_INPUT_SIDE,
            max_candidate_side=SIGNAGE_MAX_CANDIDATE_SIDE,
        )
        _OCR_LOG.info("OCR signage: stage=%s jobs=%s", result.stage,
                      result.unique_ocr_jobs)
        return result.text.strip()
    finally:
        _OCR_LOG.info("OCR end: type=%s elapsed=%.2fs", scan_type,
                      perf_counter() - started)
        _OCR_LOCK.release()


@router.post(
    "",
    response_model=DocumentResponse,
    status_code=status.HTTP_201_CREATED,
)
async def create_document(
    file: UploadFile = File(...),
    store_image: bool = Form(False),
    scan_type: ScanType = Form("signage"),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> DocumentRecord:
    image_bytes = await file.read(
        MAX_UPLOAD_BYTES + 1
    )

    await file.close()

    if not image_bytes:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="The uploaded image is empty.",
        )

    if len(image_bytes) > MAX_UPLOAD_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="The image must not exceed 10 MB.",
        )

    original_filename = None

    if file.filename:
        original_filename = Path(
            file.filename
        ).name

    try:
        with Image.open(
            BytesIO(image_bytes)
        ) as image:
            if (
                image.width * image.height
                > MAX_IMAGE_PIXELS
            ):
                raise HTTPException(
                    status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                    detail=(
                        "The image dimensions are too large."
                    ),
                )

            extension, detected_mime_type = (
                _detect_image_metadata(image)
            )

            # Fully decode the upload once so malformed/truncated
            # image files fail before OCR begins.
            image.load()

    except HTTPException:
        raise

    except (
        UnidentifiedImageError,
        OSError,
        Image.DecompressionBombError,
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                "The uploaded file is not a valid image."
            ),
        )

    try:
        original_ocr_text = await to_thread(
            _extract_text_guarded, image_bytes, scan_type,
        )

    except OCRBusyError:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Another OCR request is still processing. Try again after it finishes.",
        )

    except FileNotFoundError:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=(
                "The OCR model or Tesseract executable "
                "is not available on the server."
            ),
        )

    except RuntimeError:
        _OCR_LOG.exception("OCR processing failed")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="OCR processing failed.",
        )

    if not original_ocr_text:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=(
                "No readable text was detected "
                "in the image."
            ),
        )

    stored_relative_path: str | None = None

    if store_image:
        try:
            stored_relative_path = (
                _save_original_image(
                    image_bytes=image_bytes,
                    owner_user_id=current_user.id,
                    extension=extension,
                )
            )

        except OSError:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=(
                    "The image could not be saved."
                ),
            )

    document = DocumentRecord(
        owner_user_id=current_user.id,
        scan_type=scan_type,
        original_ocr_text=original_ocr_text,
        edited_ocr_text=original_ocr_text,
        image_stored=store_image,
        image_path=stored_relative_path,
        original_filename=original_filename,
        image_mime_type=detected_mime_type,
    )

    try:
        db.add(document)
        db.commit()
        db.refresh(document)

    except SQLAlchemyError:
        db.rollback()

        if stored_relative_path is not None:
            try:
                stored_file = (
                    BACKEND_DIR
                    / stored_relative_path
                )

                stored_file.unlink(
                    missing_ok=True
                )

            except OSError:
                pass

        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=(
                "The document history record "
                "could not be saved."
            ),
        )

    return document


@router.get(
    "",
    response_model=list[DocumentResponse],
)
def list_documents(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[DocumentRecord]:
    documents = db.scalars(
        select(DocumentRecord)
        .where(
            DocumentRecord.owner_user_id
            == current_user.id
        )
        .order_by(
            DocumentRecord.created_at.desc()
        )
    ).all()

    return list(documents)


@router.get(
    "/{document_id}",
    response_model=DocumentResponse,
)
def get_document(
    document_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> DocumentRecord:
    return _get_owned_document(
        document_id,
        current_user,
        db,
    )


@router.get(
    "/{document_id}/image",
)
def get_document_image(
    document_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> FileResponse:
    document = _get_owned_document(
        document_id,
        current_user,
        db,
    )

    if (
        not document.image_stored
        or not document.image_path
    ):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=(
                "This document does not have "
                "a stored image."
            ),
        )

    image_path = _resolve_stored_image_path(
        document.image_path
    )

    if not image_path.is_file():
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="The stored image could not be found.",
        )

    return FileResponse(
        path=image_path,
        media_type=(
            document.image_mime_type
            or "application/octet-stream"
        ),
    )


@router.patch(
    "/{document_id}",
    response_model=DocumentResponse,
)
def update_document(
    document_id: int,
    data: DocumentUpdateRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> DocumentRecord:
    document = _get_owned_document(
        document_id,
        current_user,
        db,
    )

    document.edited_ocr_text = (
        data.edited_ocr_text
    )

    try:
        db.commit()
        db.refresh(document)

    except SQLAlchemyError:
        db.rollback()

        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=(
                "The document could not be updated."
            ),
        )

    return document


@router.delete(
    "/{document_id}",
    status_code=status.HTTP_204_NO_CONTENT,
)
def delete_document(
    document_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    document = _get_owned_document(
        document_id,
        current_user,
        db,
    )

    stored_image_path: Path | None = None

    if (
        document.image_stored
        and document.image_path
    ):
        stored_image_path = (
            _resolve_stored_image_path(
                document.image_path
            )
        )

    try:
        db.delete(document)
        db.commit()

    except SQLAlchemyError:
        db.rollback()

        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=(
                "The document could not be deleted."
            ),
        )

    if stored_image_path is not None:
        try:
            stored_image_path.unlink(
                missing_ok=True
            )

        except OSError:
            # The history record is already deleted.
            # Avoid exposing internal filesystem details.
            pass

    return Response(
        status_code=status.HTTP_204_NO_CONTENT
    )
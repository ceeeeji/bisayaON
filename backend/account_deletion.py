"""Delete a user and their privately stored scan images."""
import logging
from pathlib import Path

from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from models import DocumentRecord, User


logger = logging.getLogger(__name__)
_storage_root = Path(__file__).resolve().parent / "storage" / "document_images"


def delete_account(db: Session, user: User) -> None:
    user_id = user.id
    # The database cascades OTP challenges, documents, translations and settings.
    # Activity logs retain their events with nullable actor/target references.
    paths = db.scalars(
        select(DocumentRecord.image_path).where(
            DocumentRecord.owner_user_id == user_id,
            DocumentRecord.image_stored.is_(True),
            DocumentRecord.image_path.is_not(None),
        )
    ).all()
    storage_root = _storage_root.resolve()
    user_directory = (storage_root / f"user_{user_id}").resolve()
    try:
        db.delete(user)
        db.commit()
    except SQLAlchemyError as exc:
        db.rollback()
        raise HTTPException(500, "The account could not be deleted. Please try again.") from exc

    for relative_path in paths:
        try:
            image = (Path(__file__).resolve().parent / relative_path).resolve()
            if not user_directory.is_relative_to(storage_root) or image.parent != user_directory:
                logger.warning("Skipped an unexpected account image path for user %s", user_id)
                continue
            image.unlink(missing_ok=True)
        except OSError:
            logger.exception("Could not remove a stored scan image for user %s", user_id)
    if user_directory.is_relative_to(storage_root):
        try:
            user_directory.rmdir()
        except OSError:
            # The folder may already be gone or contain an unrelated file.
            pass

from datetime import datetime
from typing import Literal
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict
from sqlalchemy import func
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session
from database import get_db
from models import UserSettings, User
from security import get_current_user

router = APIRouter(prefix="/api/account/settings", tags=["Account settings"])

class SettingsResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    dark_mode: bool = False
    default_translation_direction: Literal["ceb_to_en", "en_to_ceb"] = "ceb_to_en"
    show_document_history: bool = True
    updated_at: datetime | None = None

class SettingsPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    dark_mode: bool | None = None
    default_translation_direction: Literal["ceb_to_en", "en_to_ceb"] | None = None
    show_document_history: bool | None = None

@router.get("", response_model=SettingsResponse)
def get_settings(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    row = db.get(UserSettings, user.id)
    return row if row is not None else SettingsResponse()

@router.patch("", response_model=SettingsResponse)
def patch_settings(data: SettingsPatch, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    values = data.model_dump(exclude_unset=True)
    if not values or any(v is None for v in values.values()):
        raise HTTPException(422, "Provide at least one non-null preference.")
    stmt = insert(UserSettings).values(user_id=user.id, **values)
    stmt = stmt.on_conflict_do_update(index_elements=[UserSettings.user_id], set_={**values, "updated_at": func.now()})
    db.execute(stmt)
    db.commit()
    return db.get(UserSettings, user.id)

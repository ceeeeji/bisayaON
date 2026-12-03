from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Response, status
from pydantic import BaseModel, ConfigDict, Field
from pwdlib import PasswordHash
from sqlalchemy import select
from sqlalchemy.orm import Session

from database import get_db
from audit import add_event, audit_failures, identify_actor
from models import User
from security import get_current_user
from account_deletion import delete_account

router = APIRouter(prefix="/api/account", tags=["Account"])
password_hasher = PasswordHash.recommended()


class PasswordUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    current_password: str = Field(min_length=1, max_length=128, repr=False)
    new_password: str = Field(min_length=8, max_length=128, repr=False)


class AccountDeleteRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    current_password: str = Field(min_length=1, max_length=128, repr=False)


def locked_user(db: Session, user_id: int) -> User:
    # Read the latest hash under a row lock so simultaneous changes serialize.
    user = db.scalar(
        select(User)
        .where(User.id == user_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    if user is None:
        raise HTTPException(status_code=401, detail="Please log in again.")
    return user


@router.post("/password")
@audit_failures("password_change")
def change_password(
    payload: PasswordUpdate,
    current_user: Annotated[User, Depends(get_current_user)],
    db: Annotated[Session, Depends(get_db)],
):
    identify_actor(db, current_user)
    user = locked_user(db, current_user.id)
    if not password_hasher.verify(payload.current_password, user.password_hash):
        raise HTTPException(status_code=400, detail="Your current password is incorrect.")
    if payload.current_password == payload.new_password:
        raise HTTPException(status_code=400, detail="Choose a different new password.")
    user.password_hash = password_hasher.hash(payload.new_password)
    add_event(db, "password_change", actor=user.id, target=user.id)
    db.commit()
    return {"message": "Password updated successfully."}


@router.delete("", status_code=status.HTTP_204_NO_CONTENT)
@audit_failures("account_deletion")
def delete_own_account(
    payload: AccountDeleteRequest,
    current_user: Annotated[User, Depends(get_current_user)],
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    identify_actor(db, current_user)
    user = locked_user(db, current_user.id)
    if user.role != "user":
        raise HTTPException(403, "Administrator accounts cannot be deleted here.")
    if not password_hasher.verify(payload.current_password, user.password_hash):
        raise HTTPException(400, "Your current password is incorrect.")
    # Keep an audit event without retaining personal account data after deletion.
    add_event(db, "account_deletion", description="Account deleted by its owner.")
    delete_account(db, user)
    return Response(status_code=status.HTTP_204_NO_CONTENT)

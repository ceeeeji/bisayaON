from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict
from sqlalchemy import select
from sqlalchemy.orm import Session

from database import get_db
from models import User
from security import require_admin


router = APIRouter(
    prefix="/api/admin",
    tags=["Administration"],
)


# ============================================================
# RESPONSE MODEL
# ============================================================

class AdminUserResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    email: str
    role: str
    is_active: bool


# ============================================================
# REQUEST MODEL FOR ACTIVATING / DEACTIVATING USER
# ============================================================

class UserStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    is_active: bool


# ============================================================
# GET /api/admin/users
# View all user accounts
# ADMIN ONLY
# ============================================================

@router.get(
    "/users",
    response_model=list[AdminUserResponse],
)
def get_users(
    admin: Annotated[User, Depends(require_admin)],
    db: Annotated[Session, Depends(get_db)],
):
    users = db.scalars(
        select(User).order_by(User.id)
    ).all()

    return users


# ============================================================
# PATCH /api/admin/users/{user_id}/status
# Activate or deactivate a regular user account
# ADMIN ONLY
# ============================================================

@router.patch(
    "/users/{user_id}/status",
    response_model=AdminUserResponse,
)
def update_user_status(
    user_id: int,
    payload: UserStatusUpdate,
    admin: Annotated[User, Depends(require_admin)],
    db: Annotated[Session, Depends(get_db)],
):
    user = db.get(User, user_id)

    if user is None:
        raise HTTPException(
            status_code=404,
            detail="User account not found.",
        )

    if user.role == "admin":
        raise HTTPException(
            status_code=403,
            detail="Administrator accounts cannot be modified here.",
        )

    user.is_active = payload.is_active

    db.commit()
    db.refresh(user)

    return user
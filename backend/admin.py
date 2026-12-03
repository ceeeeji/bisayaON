from datetime import datetime
from typing import Annotated, Literal
from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from pydantic import BaseModel, ConfigDict
from sqlalchemy import select, or_
from sqlalchemy.orm import Session, aliased
from database import get_db
from models import User, ActivityLog
from security import require_admin
from audit import add_event, audit_failures, identify_actor, identify_target
from account_deletion import delete_account

router = APIRouter(prefix="/api/admin", tags=["Administration"])

class AdminUserResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    username: str
    email: str
    role: str
    is_active: bool
    created_at: datetime
    email_verified_at: datetime | None
    last_login_at: datetime | None

class UserStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    is_active: bool

@router.get("/users", response_model=list[AdminUserResponse])
def get_users(admin: Annotated[User, Depends(require_admin)], db: Annotated[Session, Depends(get_db)],
              search: str = Query("", max_length=254), active: bool | None = None, verified: bool | None = None,
              offset: int = Query(0, ge=0), limit: int = Query(50, ge=1, le=100)):
    stmt = select(User)
    if search.strip():
        term = search.strip()
        stmt = stmt.where(or_(User.username.icontains(term, autoescape=True), User.email.icontains(term, autoescape=True)))
    if active is not None:
        stmt = stmt.where(User.is_active == active)
    if verified is not None:
        stmt = stmt.where(User.email_verified_at.is_not(None) if verified else User.email_verified_at.is_(None))
    return db.scalars(stmt.order_by(User.id).offset(offset).limit(limit)).all()

@router.patch("/users/{user_id}/status", response_model=AdminUserResponse)
@audit_failures("account_status_change")
def update_user_status(user_id: int, payload: UserStatusUpdate, admin: Annotated[User, Depends(require_admin)], db: Annotated[Session, Depends(get_db)]):
    identify_actor(db, admin)
    user = db.scalar(select(User).where(User.id == user_id).with_for_update())
    identify_target(db, user)
    if user is None:
        raise HTTPException(404, "User account not found.")
    if user.role != "user":
        raise HTTPException(403, "Administrator accounts cannot be modified here.")
    if user.is_active != payload.is_active:
        user.is_active = payload.is_active
        add_event(db, "account_activation" if payload.is_active else "account_deactivation", actor=admin.id, target=user.id)
    db.commit()
    db.refresh(user)
    return user

@router.delete("/users/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
@audit_failures("account_deletion")
def delete_user(user_id: int, admin: Annotated[User, Depends(require_admin)], db: Annotated[Session, Depends(get_db)]) -> Response:
    identify_actor(db, admin)
    user = db.scalar(select(User).where(User.id == user_id).with_for_update())
    identify_target(db, user)
    if user is None:
        raise HTTPException(404, "User account not found.")
    if user.role != "user":
        raise HTTPException(403, "Administrator accounts cannot be deleted here.")
    add_event(db, "account_deletion", actor=admin.id, description="Account deleted by an administrator.")
    delete_account(db, user)
    return Response(status_code=status.HTTP_204_NO_CONTENT)

class LogResponse(BaseModel):
    id: int
    actor_user_id: int | None
    target_user_id: int | None
    actor_username: str | None
    target_username: str | None
    activity_type: str
    status: str
    description: str | None
    created_at: datetime

@router.get("/activity-logs", response_model=list[LogResponse])
def list_logs(admin: Annotated[User, Depends(require_admin)], db: Annotated[Session, Depends(get_db)],
              search: str = Query("", max_length=254), activity_type: str | None = Query(None, max_length=50),
              status: Literal["success", "failed"] | None = None, start: datetime | None = None, end: datetime | None = None,
              offset: int = Query(0, ge=0), limit: int = Query(50, ge=1, le=100)):
    actor, target = aliased(User), aliased(User)
    stmt = select(ActivityLog, actor.username, target.username).outerjoin(actor, actor.id == ActivityLog.actor_user_id).outerjoin(target, target.id == ActivityLog.target_user_id)
    if search.strip():
        term = search.strip()
        stmt = stmt.where(or_(actor.username.icontains(term, autoescape=True), target.username.icontains(term, autoescape=True), ActivityLog.activity_type.icontains(term, autoescape=True)))
    if activity_type:
        stmt = stmt.where(ActivityLog.activity_type == activity_type)
    if status:
        stmt = stmt.where(ActivityLog.status == status)
    if any(x is not None and x.utcoffset() is None for x in (start, end)):
        raise HTTPException(422, "Dates must include a timezone offset.")
    if start and end and start >= end:
        raise HTTPException(422, "End must be after start.")
    if start:
        stmt = stmt.where(ActivityLog.created_at >= start)
    if end:
        stmt = stmt.where(ActivityLog.created_at < end)
    rows = db.execute(stmt.order_by(ActivityLog.created_at.desc(), ActivityLog.id.desc()).offset(offset).limit(limit)).all()
    return [LogResponse(id=log.id, actor_user_id=log.actor_user_id, target_user_id=log.target_user_id,
                        actor_username=a, target_username=t, activity_type=log.activity_type, status=log.status,
                        description=log.description, created_at=log.created_at) for log, a, t in rows]

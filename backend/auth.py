from datetime import datetime, timezone
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException
from pydantic import (
    BaseModel,
    ConfigDict,
    EmailStr,
    Field,
    field_validator,
)
from pwdlib import PasswordHash
from sqlalchemy import or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from database import get_db
from models import User

from security import (
    create_access_token,
    get_current_user,
    settings as security_settings,
)

router = APIRouter(prefix="/api/auth", tags=["Authentication"])
password_hasher = PasswordHash.recommended()


class RegisterRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    username: str = Field(
        min_length=3,
        max_length=50,
        pattern=r"^[a-z0-9_]+$",
    )
    email: EmailStr = Field(max_length=254)
    password: str = Field(min_length=8, max_length=128, repr=False)
    privacy_accepted: bool = Field(strict=True)

    @field_validator("username", "email", mode="before")
    @classmethod
    def normalize_identifiers(cls, value):
        if isinstance(value, str):
            return value.strip().lower()
        return value

    @field_validator("privacy_accepted")
    @classmethod
    def require_privacy_acceptance(cls, value):
        if not value:
            raise ValueError("Please accept the privacy policy.")
        return value


class UserResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    email: EmailStr
    role: str


@router.post("/register", response_model=UserResponse, status_code=201)
def register(
    data: RegisterRequest,
    db: Annotated[Session, Depends(get_db)],
):
    existing_user = db.scalar(
        select(User.id).where(
            or_(
                User.email == str(data.email),
                User.username == data.username,
            )
        )
    )

    if existing_user is not None:
        raise HTTPException(
            status_code=409,
            detail="That email or username is already registered.",
        )

    user = User(
        username=data.username,
        email=str(data.email),
        password_hash=password_hasher.hash(data.password),
        role="user",
        privacy_accepted_at=datetime.now(timezone.utc),
    )

    db.add(user)

    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        if getattr(exc.orig, "sqlstate", None) == "23505":
            raise HTTPException(
                status_code=409,
                detail="That email or username is already registered.",
            ) from None
        raise

    db.refresh(user)
    return user

class LoginRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: EmailStr = Field(max_length=254)
    password: str = Field(min_length=1, max_length=128, repr=False)

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value):
        if isinstance(value, str):
            return value.strip().lower()
        return value


class LoginResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    user: UserResponse


_dummy_password_hash = password_hasher.hash(
    "This-is-only-for-missing-account-checks"
)


@router.post("/login", response_model=LoginResponse)
def login(
    data: LoginRequest,
    db: Annotated[Session, Depends(get_db)],
):
    user = db.scalar(
        select(User).where(User.email == str(data.email))
    )

    stored_hash = (
        user.password_hash if user is not None
        else _dummy_password_hash
    )

    password_valid = password_hasher.verify(
        data.password,
        stored_hash,
    )

    if user is None or not password_valid:
        raise HTTPException(
            status_code=401,
            detail="Incorrect email or password.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    return LoginResponse(
        access_token=create_access_token(user.id),
        expires_in=security_settings.JWT_ACCESS_TOKEN_MINUTES * 60,
        user=UserResponse.model_validate(user),
    )


@router.get("/me", response_model=UserResponse)
def read_current_user(
    user: Annotated[User, Depends(get_current_user)],
):
    return user
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Annotated

import jwt
from fastapi import Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from jwt.exceptions import InvalidTokenError
from pydantic import Field, SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy.orm import Session

from database import get_db
from models import User


class SecuritySettings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=Path(__file__).resolve().parent / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        hide_input_in_errors=True,
    )

    JWT_SECRET_KEY: SecretStr = Field(min_length=32)

    JWT_ACCESS_TOKEN_MINUTES: int = Field(
        default=30,
        ge=1,
        le=1440,
    )


settings = SecuritySettings()

bearer = HTTPBearer(auto_error=False)


def authentication_error() -> HTTPException:
    return HTTPException(
        status_code=401,
        detail="Please log in again.",
        headers={
            "WWW-Authenticate": "Bearer"
        },
    )


def create_access_token(user_id: int) -> str:
    now = datetime.now(timezone.utc)

    return jwt.encode(
        {
            "sub": str(user_id),
            "iat": now,
            "exp": now
            + timedelta(
                minutes=settings.JWT_ACCESS_TOKEN_MINUTES
            ),
            "iss": "bisayaON",
            "aud": "bisayaON-api",
        },
        settings.JWT_SECRET_KEY.get_secret_value(),
        algorithm="HS256",
    )


def get_current_user(
    credentials: Annotated[
        HTTPAuthorizationCredentials | None,
        Depends(bearer),
    ],
    db: Annotated[
        Session,
        Depends(get_db),
    ],
) -> User:
    if credentials is None:
        raise authentication_error()

    try:
        payload = jwt.decode(
            credentials.credentials,
            settings.JWT_SECRET_KEY.get_secret_value(),
            algorithms=["HS256"],
            issuer="bisayaON",
            audience="bisayaON-api",
            options={
                "require": [
                    "sub",
                    "iat",
                    "exp",
                    "iss",
                    "aud",
                ]
            },
        )

        subject = payload["sub"]

        if (
            not isinstance(subject, str)
            or not subject.isascii()
            or not subject.isdecimal()
            or len(subject) > 10
        ):
            raise authentication_error()

        user_id = int(subject)

        if not 1 <= user_id <= 2147483647:
            raise authentication_error()

    except InvalidTokenError:
        raise authentication_error() from None

    user = db.get(
        User,
        user_id,
    )

    if user is None:
        raise authentication_error()

    if not user.is_active:
        raise HTTPException(
            status_code=403,
            detail=(
                "This account has been deactivated. "
                "Please contact an administrator."
            ),
        )

    if user.email_verified_at is None:
        raise HTTPException(
            status_code=403,
            detail=(
                "This email address has not "
                "been verified."
            ),
        )

    return user


def require_admin(
    current_user: Annotated[
        User,
        Depends(get_current_user),
    ],
) -> User:
    if current_user.role != "admin":
        raise HTTPException(
            status_code=403,
            detail="Administrator access required.",
        )

    return current_user
from datetime import datetime, timedelta, timezone
from math import ceil
from pathlib import Path
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import (
    BaseModel,
    ConfigDict,
    EmailStr,
    Field,
    SecretStr,
    field_validator,
    model_validator,
)
from pydantic_settings import BaseSettings, SettingsConfigDict
from pwdlib import PasswordHash
from sqlalchemy import or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from database import get_db
from audit import add_event, audit_failures, identify_target, identify_event
from mailer import MailDeliveryError, send_otp_email
from models import EmailOtpChallenge, User
from otp import (
    OTP_EXPIRY_MINUTES,
    OTP_MAX_ATTEMPTS,
    OTP_RESEND_COOLDOWN_SECONDS,
    generate_otp,
    hash_otp,
    verify_otp,
)
from security import (
    create_access_token,
    get_current_user,
    settings as security_settings,
)


router = APIRouter(
    prefix="/api/auth",
    tags=["Authentication"],
)

password_hasher = PasswordHash.recommended()

DORMANT_LOGIN_DAYS = 31
OTP_ACCOUNT_LOCKOUT_MINUTES = 15

LoginOtpPurpose = Literal[
    "registration",
    "dormant_login",
]

OtpPurpose = Literal[
    "registration",
    "dormant_login",
    "password_reset",
]

FORGOT_PASSWORD_MESSAGE = (
    "If an eligible account exists for that email, "
    "a password reset code has been sent."
)


class OtpAuthSettings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=Path(__file__).resolve().parent / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        hide_input_in_errors=True,
    )

    OTP_HMAC_SECRET: SecretStr


otp_settings = OtpAuthSettings()


class RegisterRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    username: str = Field(
        min_length=3,
        max_length=50,
        pattern=r"^[a-z0-9_]+$",
    )

    email: EmailStr = Field(max_length=254)

    password: str = Field(
        min_length=8,
        max_length=128,
        repr=False,
    )

    privacy_accepted: bool = Field(strict=True)

    @field_validator(
        "username",
        "email",
        mode="before",
    )
    @classmethod
    def normalize_identifiers(cls, value):
        if isinstance(value, str):
            return value.strip().lower()

        return value

    @field_validator("privacy_accepted")
    @classmethod
    def require_privacy_acceptance(cls, value):
        if not value:
            raise ValueError(
                "Please accept the privacy policy."
            )

        return value


class UserResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    email: EmailStr
    role: str


class OtpChallengeResponse(BaseModel):
    verification_required: Literal[True] = True

    challenge_id: int

    purpose: LoginOtpPurpose

    expires_in: int
    resend_available_in: int
    message: str


class LoginRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    identifier: str = Field(
        min_length=3,
        max_length=254,
    )

    password: str = Field(
        min_length=1,
        max_length=128,
        repr=False,
    )

    @field_validator(
        "identifier",
        mode="before",
    )
    @classmethod
    def normalize_identifier(cls, value):
        if isinstance(value, str):
            return value.strip().lower()

        return value


class LoginResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    user: UserResponse


class VerifyOtpRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    challenge_id: int = Field(gt=0)

    otp: str = Field(
        min_length=6,
        max_length=6,
        pattern=r"^\d{6}$",
    )

    @field_validator(
        "otp",
        mode="before",
    )
    @classmethod
    def normalize_otp(cls, value):
        if isinstance(value, str):
            return value.strip()

        return value


class ForgotPasswordRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: EmailStr = Field(max_length=254)

    @field_validator(
        "email",
        mode="before",
    )
    @classmethod
    def normalize_email(cls, value):
        if isinstance(value, str):
            return value.strip().lower()

        return value


class ForgotPasswordResponse(BaseModel):
    message: str


class ResetPasswordRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: EmailStr = Field(max_length=254)

    otp: str = Field(
        min_length=6,
        max_length=6,
        pattern=r"^\d{6}$",
    )

    new_password: str = Field(
        min_length=8,
        max_length=128,
        repr=False,
    )

    confirm_new_password: str = Field(
        min_length=8,
        max_length=128,
        repr=False,
    )

    @field_validator(
        "email",
        mode="before",
    )
    @classmethod
    def normalize_reset_email(cls, value):
        if isinstance(value, str):
            return value.strip().lower()

        return value

    @field_validator(
        "otp",
        mode="before",
    )
    @classmethod
    def normalize_reset_otp(cls, value):
        if isinstance(value, str):
            return value.strip()

        return value

    @model_validator(mode="after")
    def passwords_must_match(self):
        if (
            self.new_password
            != self.confirm_new_password
        ):
            raise ValueError(
                "New password and confirmation do not match."
            )

        return self


class PasswordResetResponse(BaseModel):
    message: str


_dummy_password_hash = password_hasher.hash(
    "This-is-only-for-missing-account-checks"
)


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _ensure_utc(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(
            tzinfo=timezone.utc
        )

    return value.astimezone(timezone.utc)


def _seconds_until(
    future_time: datetime,
    now: datetime,
) -> int:
    seconds = (
        _ensure_utc(future_time)
        - _ensure_utc(now)
    ).total_seconds()

    return max(
        0,
        ceil(seconds),
    )


def _requires_dormant_login_otp(
    user: User,
    now: datetime,
) -> bool:
    if user.last_login_at is None:
        return True

    last_login = _ensure_utc(
        user.last_login_at
    )

    return (
        now - last_login
        >= timedelta(
            days=DORMANT_LOGIN_DAYS
        )
    )


def _refresh_expired_otp_lock(
    user: User,
    now: datetime,
) -> None:
    if user.otp_locked_until is None:
        return

    locked_until = _ensure_utc(
        user.otp_locked_until
    )

    if now >= locked_until:
        user.otp_locked_until = None
        user.otp_failed_attempts = 0


def _raise_if_otp_locked(
    user: User,
    now: datetime,
) -> None:
    _refresh_expired_otp_lock(
        user,
        now,
    )

    if user.otp_locked_until is None:
        return

    retry_after = _seconds_until(
        user.otp_locked_until,
        now,
    )

    raise HTTPException(
        status_code=429,
        detail=(
            "Too many incorrect verification attempts. "
            f"Please try again in {retry_after} second(s)."
        ),
        headers={
            "Retry-After": str(retry_after),
        },
    )


def _consume_open_challenges(
    db: Session,
    user_id: int,
    now: datetime,
) -> None:
    db.execute(
        update(EmailOtpChallenge)
        .where(
            EmailOtpChallenge.user_id
            == user_id,
            EmailOtpChallenge.consumed_at.is_(
                None
            ),
        )
        .values(
            consumed_at=now
        )
    )


def _find_current_challenge(
    db: Session,
    user: User,
    purpose: OtpPurpose,
    now: datetime,
) -> EmailOtpChallenge | None:
    return db.scalar(
        select(EmailOtpChallenge)
        .where(
            EmailOtpChallenge.user_id
            == user.id,
            EmailOtpChallenge.purpose
            == purpose,
            EmailOtpChallenge.consumed_at.is_(
                None
            ),
            EmailOtpChallenge.expires_at > now,
        )
        .order_by(
            EmailOtpChallenge.created_at.desc(),
            EmailOtpChallenge.id.desc(),
        )
        .limit(1)
    )


def _prepare_otp_challenge(
    db: Session,
    user: User,
    purpose: OtpPurpose,
) -> tuple[
    EmailOtpChallenge,
    str | None,
    int,
]:
    now = _utc_now()

    _raise_if_otp_locked(
        user,
        now,
    )

    if user.otp_last_sent_at is not None:
        last_sent = _ensure_utc(
            user.otp_last_sent_at
        )

        resend_at = (
            last_sent
            + timedelta(
                seconds=OTP_RESEND_COOLDOWN_SECONDS
            )
        )

        if now < resend_at:
            current_challenge = (
                _find_current_challenge(
                    db,
                    user,
                    purpose,
                    now,
                )
            )

            if current_challenge is not None:
                return (
                    current_challenge,
                    None,
                    _seconds_until(
                        resend_at,
                        now,
                    ),
                )

            retry_after = _seconds_until(
                resend_at,
                now,
            )

            raise HTTPException(
                status_code=429,
                detail=(
                    "Please wait before requesting "
                    "another verification code."
                ),
                headers={
                    "Retry-After": str(
                        retry_after
                    ),
                },
            )

    _consume_open_challenges(
        db,
        user.id,
        now,
    )

    otp_code = generate_otp()

    challenge = EmailOtpChallenge(
        user_id=user.id,
        purpose=purpose,
        otp_hash=hash_otp(
            otp_code,
            otp_settings
            .OTP_HMAC_SECRET
            .get_secret_value(),
        ),
        expires_at=(
            now
            + timedelta(
                minutes=OTP_EXPIRY_MINUTES
            )
        ),
        attempt_count=0,
        created_at=now,
    )

    db.add(challenge)

    user.otp_last_sent_at = now

    db.flush()

    return (
        challenge,
        otp_code,
        OTP_RESEND_COOLDOWN_SECONDS,
    )


def _challenge_response(
    challenge: EmailOtpChallenge,
    *,
    resend_available_in: int,
    code_was_sent: bool,
) -> OtpChallengeResponse:
    now = _utc_now()

    if code_was_sent:
        message = (
            "A verification code has been sent "
            "to your email address."
        )
    else:
        message = (
            "A verification code was already sent "
            "recently. Please use the existing code."
        )

    return OtpChallengeResponse(
        challenge_id=challenge.id,
        purpose=challenge.purpose,
        expires_in=_seconds_until(
            challenge.expires_at,
            now,
        ),
        resend_available_in=(
            resend_available_in
        ),
        message=message,
    )


def _issue_otp_challenge(
    db: Session,
    user: User,
    purpose: LoginOtpPurpose,
    *,
    registration_created: bool = False,
) -> OtpChallengeResponse:
    challenge, otp_code, resend_available_in = (
        _prepare_otp_challenge(
            db,
            user,
            purpose,
        )
    )

    code_was_sent = otp_code is not None

    if otp_code is not None:
        try:
            send_otp_email(
                user.email,
                otp_code,
                purpose=purpose,
            )

        except MailDeliveryError:
            db.rollback()

            raise HTTPException(
                status_code=503,
                detail=(
                    "The verification email could not "
                    "be sent. Please try again."
                ),
            ) from None

        if registration_created:
            add_event(db, "registration", actor=user.id, target=user.id)
        db.commit()
        db.refresh(challenge)

    return _challenge_response(
        challenge,
        resend_available_in=(
            resend_available_in
        ),
        code_was_sent=code_was_sent,
    )


def _find_password_reset_challenge(
    db: Session,
    user: User,
) -> EmailOtpChallenge | None:
    return db.scalar(
        select(EmailOtpChallenge)
        .where(
            EmailOtpChallenge.user_id
            == user.id,
            EmailOtpChallenge.purpose
            == "password_reset",
            EmailOtpChallenge.consumed_at.is_(
                None
            ),
        )
        .order_by(
            EmailOtpChallenge.created_at.desc(),
            EmailOtpChallenge.id.desc(),
        )
        .limit(1)
    )


@router.post(
    "/register",
    response_model=OtpChallengeResponse,
    status_code=201,
)
@audit_failures("registration")
def register(
    data: RegisterRequest,
    db: Annotated[
        Session,
        Depends(get_db),
    ],
):
    existing_user = db.scalar(
        select(User.id).where(
            or_(
                User.email
                == str(data.email),
                User.username
                == data.username,
            )
        )
    )

    if existing_user is not None:
        raise HTTPException(
            status_code=409,
            detail=(
                "That email or username "
                "is already registered."
            ),
        )

    user = User(
        username=data.username,
        email=str(data.email),
        password_hash=password_hasher.hash(
            data.password
        ),
        role="user",
        privacy_accepted_at=_utc_now(),
        email_verified_at=None,
        last_login_at=None,
        otp_failed_attempts=0,
        otp_locked_until=None,
        otp_last_sent_at=None,
    )

    db.add(user)

    try:
        db.flush()

        response = _issue_otp_challenge(
            db,
            user,
            "registration",
            registration_created=True,
        )

    except IntegrityError as exc:
        db.rollback()

        if getattr(
            exc.orig,
            "sqlstate",
            None,
        ) == "23505":
            raise HTTPException(
                status_code=409,
                detail=(
                    "That email or username "
                    "is already registered."
                ),
            ) from None

        raise

    return response


@router.post(
    "/login",
    response_model=(
        LoginResponse
        | OtpChallengeResponse
    ),
)
@audit_failures("login")
def login(
    data: LoginRequest,
    db: Annotated[
        Session,
        Depends(get_db),
    ],
):
    user = db.scalar(
        select(User)
        .where(
            or_(
                User.email == data.identifier,
                User.username == data.identifier,
            )
        )
        .with_for_update()
    )

    identify_target(db, user)
    stored_hash = (
        user.password_hash
        if user is not None
        else _dummy_password_hash
    )

    password_valid = password_hasher.verify(
        data.password,
        stored_hash,
    )

    if (
        user is None
        or not password_valid
    ):
        raise HTTPException(
            status_code=401,
            detail=(
                "Incorrect username/email or password."
            ),
            headers={
                "WWW-Authenticate": "Bearer"
            },
        )

    if not user.is_active:
        raise HTTPException(
            status_code=403,
            detail=(
                "This account has been deactivated. "
                "Please contact an administrator."
            ),
        )

    now = _utc_now()

    _refresh_expired_otp_lock(
        user,
        now,
    )

    if user.email_verified_at is None:
        return _issue_otp_challenge(
            db,
            user,
            "registration",
        )

    if _requires_dormant_login_otp(
        user,
        now,
    ):
        return _issue_otp_challenge(
            db,
            user,
            "dormant_login",
        )

    user.last_login_at = now
    add_event(db, "login", actor=user.id, target=user.id)

    db.commit()
    db.refresh(user)

    return LoginResponse(
        access_token=create_access_token(
            user.id
        ),
        expires_in=(
            security_settings
            .JWT_ACCESS_TOKEN_MINUTES
            * 60
        ),
        user=UserResponse.model_validate(
            user
        ),
    )


@router.post(
    "/forgot-password",
    response_model=ForgotPasswordResponse,
    status_code=202,
)
def forgot_password(
    data: ForgotPasswordRequest,
    db: Annotated[
        Session,
        Depends(get_db),
    ],
):
    user = db.scalar(
        select(User)
        .where(
            User.email == str(data.email)
        )
        .with_for_update()
    )

    if (
        user is None
        or not user.is_active
        or user.email_verified_at is None
    ):
        return ForgotPasswordResponse(
            message=FORGOT_PASSWORD_MESSAGE
        )

    try:
        challenge, otp_code, _ = (
            _prepare_otp_challenge(
                db,
                user,
                "password_reset",
            )
        )

    except HTTPException as exc:
        db.rollback()

        if exc.status_code == 429:
            return ForgotPasswordResponse(
                message=FORGOT_PASSWORD_MESSAGE
            )

        raise

    if otp_code is None:
        db.commit()

        return ForgotPasswordResponse(
            message=FORGOT_PASSWORD_MESSAGE
        )

    try:
        send_otp_email(
            user.email,
            otp_code,
            purpose="password_reset",
        )

    except MailDeliveryError:
        db.rollback()

        # Keep the public response generic so this endpoint
        # cannot be used to confirm whether an account exists.
        return ForgotPasswordResponse(
            message=FORGOT_PASSWORD_MESSAGE
        )

    db.commit()
    db.refresh(challenge)

    return ForgotPasswordResponse(
        message=FORGOT_PASSWORD_MESSAGE
    )


@router.post(
    "/reset-password",
    response_model=PasswordResetResponse,
)
@audit_failures("password_reset")
def reset_password(
    data: ResetPasswordRequest,
    db: Annotated[
        Session,
        Depends(get_db),
    ],
):
    now = _utc_now()

    user = db.scalar(
        select(User)
        .where(
            User.email == str(data.email)
        )
        .with_for_update()
    )

    identify_target(db, user)
    if (
        user is None
        or not user.is_active
        or user.email_verified_at is None
    ):
        raise HTTPException(
            status_code=400,
            detail=(
                "The password reset code is invalid "
                "or has expired."
            ),
        )

    _raise_if_otp_locked(
        user,
        now,
    )

    challenge = _find_password_reset_challenge(
        db,
        user,
    )

    if challenge is None:
        raise HTTPException(
            status_code=400,
            detail=(
                "The password reset code is invalid "
                "or has expired."
            ),
        )

    if now >= _ensure_utc(
        challenge.expires_at
    ):
        challenge.consumed_at = now
        db.commit()

        raise HTTPException(
            status_code=400,
            detail=(
                "The password reset code is invalid "
                "or has expired."
            ),
        )

    otp_is_valid = verify_otp(
        data.otp,
        challenge.otp_hash,
        otp_settings
        .OTP_HMAC_SECRET
        .get_secret_value(),
    )

    if not otp_is_valid:
        challenge.attempt_count += 1
        user.otp_failed_attempts += 1

        if (
            user.otp_failed_attempts
            >= OTP_MAX_ATTEMPTS
        ):
            user.otp_locked_until = (
                now
                + timedelta(
                    minutes=(
                        OTP_ACCOUNT_LOCKOUT_MINUTES
                    )
                )
            )

            _consume_open_challenges(
                db,
                user.id,
                now,
            )

            retry_after = _seconds_until(
                user.otp_locked_until,
                now,
            )

            db.commit()

            raise HTTPException(
                status_code=429,
                detail=(
                    "Too many incorrect verification "
                    "attempts. OTP verification is "
                    f"temporarily locked for "
                    f"{OTP_ACCOUNT_LOCKOUT_MINUTES} "
                    "minutes."
                ),
                headers={
                    "Retry-After": str(
                        retry_after
                    ),
                },
            )

        db.commit()

        raise HTTPException(
            status_code=400,
            detail=(
                "The password reset code is invalid "
                "or has expired."
            ),
        )

    if password_hasher.verify(
        data.new_password,
        user.password_hash,
    ):
        raise HTTPException(
            status_code=400,
            detail=(
                "Choose a new password that is different "
                "from your current password."
            ),
        )

    user.password_hash = password_hasher.hash(
        data.new_password
    )

    user.otp_failed_attempts = 0
    user.otp_locked_until = None
    user.otp_last_sent_at = None

    _consume_open_challenges(
        db,
        user.id,
        now,
    )

    add_event(db, "password_reset", actor=user.id, target=user.id)
    db.commit()

    return PasswordResetResponse(
        message=(
            "Password reset successfully. "
            "You can now sign in with your new password."
        )
    )


@router.post(
    "/verify-otp",
    response_model=LoginResponse,
)
@audit_failures("email_verification")
def verify_email_otp(
    data: VerifyOtpRequest,
    db: Annotated[
        Session,
        Depends(get_db),
    ],
):
    now = _utc_now()

    initial_challenge = db.get(
        EmailOtpChallenge,
        data.challenge_id,
    )

    if initial_challenge is not None and initial_challenge.purpose == "dormant_login":
        identify_event(db, "login_otp_verification")

    if initial_challenge is None:
        raise HTTPException(
            status_code=400,
            detail=(
                "This verification challenge "
                "is no longer valid."
            ),
        )

    user = db.scalar(
        select(User)
        .where(
            User.id
            == initial_challenge.user_id
        )
        .with_for_update()
    )

    identify_target(db, user)
    if user is None:
        raise HTTPException(
            status_code=400,
            detail=(
                "This verification challenge "
                "is no longer valid."
            ),
        )

    challenge = db.scalar(
        select(EmailOtpChallenge)
        .where(
            EmailOtpChallenge.id
            == data.challenge_id
        )
        .with_for_update()
    )

    if (
        challenge is None
        or challenge.user_id != user.id
        or challenge.consumed_at is not None
    ):
        raise HTTPException(
            status_code=400,
            detail=(
                "This verification challenge "
                "is no longer valid."
            ),
        )

    if not user.is_active:
        raise HTTPException(
            status_code=403,
            detail=(
                "This account has been deactivated. "
                "Please contact an administrator."
            ),
        )

    _raise_if_otp_locked(
        user,
        now,
    )

    if now >= _ensure_utc(
        challenge.expires_at
    ):
        challenge.consumed_at = now

        db.commit()

        raise HTTPException(
            status_code=400,
            detail=(
                "The verification code has expired. "
                "Please sign in again to request "
                "a new code."
            ),
        )

    otp_is_valid = verify_otp(
        data.otp,
        challenge.otp_hash,
        otp_settings
        .OTP_HMAC_SECRET
        .get_secret_value(),
    )

    if not otp_is_valid:
        challenge.attempt_count += 1
        user.otp_failed_attempts += 1

        attempts_remaining = max(
            0,
            OTP_MAX_ATTEMPTS
            - user.otp_failed_attempts,
        )

        if (
            user.otp_failed_attempts
            >= OTP_MAX_ATTEMPTS
        ):
            user.otp_locked_until = (
                now
                + timedelta(
                    minutes=(
                        OTP_ACCOUNT_LOCKOUT_MINUTES
                    )
                )
            )

            _consume_open_challenges(
                db,
                user.id,
                now,
            )

            retry_after = _seconds_until(
                user.otp_locked_until,
                now,
            )

            db.commit()

            raise HTTPException(
                status_code=429,
                detail=(
                    "Too many incorrect verification "
                    "attempts. OTP verification is "
                    f"temporarily locked for "
                    f"{OTP_ACCOUNT_LOCKOUT_MINUTES} "
                    "minutes."
                ),
                headers={
                    "Retry-After": str(
                        retry_after
                    ),
                },
            )

        db.commit()

        raise HTTPException(
            status_code=400,
            detail=(
                "Incorrect verification code. "
                f"{attempts_remaining} attempt(s) "
                "remaining."
            ),
        )

    if challenge.purpose == "registration":
        if user.email_verified_at is None:
            user.email_verified_at = now

    elif challenge.purpose == "dormant_login":
        if user.email_verified_at is None:
            raise HTTPException(
                status_code=400,
                detail=(
                    "The account email has not "
                    "been verified."
                ),
            )

    else:
        raise HTTPException(
            status_code=400,
            detail=(
                "This verification challenge "
                "has an unsupported purpose."
            ),
        )

    user.otp_failed_attempts = 0
    user.otp_locked_until = None
    user.last_login_at = now

    _consume_open_challenges(
        db,
        user.id,
        now,
    )

    if challenge.purpose == "registration":
        add_event(db, "email_verification", actor=user.id, target=user.id)
    else:
        add_event(db, "login_otp_verification", actor=user.id, target=user.id)
    add_event(db, "login", actor=user.id, target=user.id)
    db.commit()
    db.refresh(user)

    return LoginResponse(
        access_token=create_access_token(
            user.id
        ),
        expires_in=(
            security_settings
            .JWT_ACCESS_TOKEN_MINUTES
            * 60
        ),
        user=UserResponse.model_validate(
            user
        ),
    )


@router.get(
    "/me",
    response_model=UserResponse,
)
def read_current_user(
    user: Annotated[
        User,
        Depends(get_current_user),
    ],
):
    return user
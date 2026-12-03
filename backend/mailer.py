import smtplib
import ssl
from email.message import EmailMessage
from email.utils import formataddr
from pathlib import Path

from pydantic import EmailStr, Field, SecretStr, TypeAdapter
from pydantic_settings import BaseSettings, SettingsConfigDict

from otp import generate_otp, is_valid_otp_format


class MailSettings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=Path(__file__).resolve().parent / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        hide_input_in_errors=True,
    )

    SMTP_HOST: str
    SMTP_PORT: int = Field(default=587, ge=1, le=65535)

    SMTP_USERNAME: EmailStr
    SMTP_PASSWORD: SecretStr

    SMTP_FROM_EMAIL: EmailStr
    SMTP_FROM_NAME: str = "bisayaON"

    SMTP_TIMEOUT_SECONDS: int = Field(default=15, ge=5, le=60)


settings = MailSettings()

email_adapter = TypeAdapter(EmailStr)


class MailDeliveryError(Exception):
    """Raised when an email could not be delivered."""


def send_otp_email(
    to_email: str,
    otp: str,
    *,
    purpose: str,
) -> None:
    """
    Send a bisayaON OTP through the configured SMTP server.

    The OTP itself is supplied by the caller and is never stored here.
    """
    recipient = str(email_adapter.validate_python(to_email))

    if not is_valid_otp_format(otp):
        raise ValueError("OTP must contain exactly 6 numeric digits.")

    if purpose == "registration":
        subject = "Verify your bisayaON account"
        heading = "Welcome to bisayaON"
        explanation = (
            "Use the verification code below to verify your email "
            "and finish creating your account."
        )

    elif purpose == "dormant_login":
        subject = "Verify your bisayaON sign-in"
        heading = "Verify your sign-in"
        explanation = (
            "Your bisayaON account requires email verification "
            "because it has not been used for at least 31 days."
        )

    elif purpose == "password_reset":
        subject = "Reset your bisayaON password"
        heading = "Reset your password"
        explanation = (
            "Use the verification code below to reset the password "
            "for your bisayaON account."
        )

    else:
        raise ValueError("Unsupported OTP purpose.")

    message = EmailMessage()

    message["Subject"] = subject
    message["From"] = formataddr(
        (
            settings.SMTP_FROM_NAME,
            str(settings.SMTP_FROM_EMAIL),
        )
    )
    message["To"] = recipient

    message.set_content(
        f"""
{heading}

{explanation}

Your verification code is:

{otp}

This code expires in 10 minutes.

If you did not request this verification, you can ignore this email.

bisayaON
Signage and Document Reader with Bisaya Text-to-Speech
""".strip()
    )

    tls_context = ssl.create_default_context()

    try:
        with smtplib.SMTP(
            settings.SMTP_HOST,
            settings.SMTP_PORT,
            timeout=settings.SMTP_TIMEOUT_SECONDS,
        ) as smtp:
            smtp.ehlo()
            smtp.starttls(context=tls_context)
            smtp.ehlo()

            smtp.login(
                str(settings.SMTP_USERNAME),
                settings.SMTP_PASSWORD.get_secret_value(),
            )

            smtp.send_message(message)

    except (
        smtplib.SMTPException,
        OSError,
    ) as exc:
        raise MailDeliveryError(
            "The verification email could not be sent."
        ) from exc


if __name__ == "__main__":
    recipient = input(
        "Enter an email address to receive the bisayaON test OTP: "
    ).strip()

    test_otp = generate_otp()

    try:
        send_otp_email(
            recipient,
            test_otp,
            purpose="registration",
        )

        print()
        print("Test verification email sent successfully.")
        print("Check the recipient inbox and spam folder.")

    except Exception as exc:
        print()
        print(f"Email test failed: {exc}")
        raise
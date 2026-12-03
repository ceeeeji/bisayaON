import hashlib
import hmac
import secrets


OTP_LENGTH = 6
OTP_EXPIRY_MINUTES = 10
OTP_MAX_ATTEMPTS = 5
OTP_RESEND_COOLDOWN_SECONDS = 60


def generate_otp() -> str:
    """
    Generate a cryptographically secure 6-digit numeric OTP.

    Leading zeroes are preserved.
    Example: "004281"
    """
    upper_bound = 10**OTP_LENGTH
    value = secrets.randbelow(upper_bound)

    return f"{value:0{OTP_LENGTH}d}"


def is_valid_otp_format(otp: str) -> bool:
    """
    Check whether the submitted OTP has exactly six numeric digits.
    """
    return len(otp) == OTP_LENGTH and otp.isdigit()


def hash_otp(otp: str, secret: str) -> str:
    """
    Create an HMAC-SHA256 digest of an OTP.

    The actual OTP must never be stored directly in the database.
    """
    if not secret:
        raise ValueError("OTP hashing secret must not be empty.")

    if not is_valid_otp_format(otp):
        raise ValueError("OTP must contain exactly 6 numeric digits.")

    return hmac.new(
        key=secret.encode("utf-8"),
        msg=otp.encode("utf-8"),
        digestmod=hashlib.sha256,
    ).hexdigest()


def verify_otp(
    submitted_otp: str,
    stored_hash: str,
    secret: str,
) -> bool:
    """
    Safely verify a submitted OTP against its stored HMAC hash.
    """
    if not is_valid_otp_format(submitted_otp):
        return False

    if not stored_hash or not secret:
        return False

    submitted_hash = hash_otp(
        submitted_otp,
        secret,
    )

    return hmac.compare_digest(
        submitted_hash,
        stored_hash,
    )
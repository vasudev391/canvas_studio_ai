import hashlib
import re
import secrets

from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError

_hasher = PasswordHasher()

PASSWORD_RULE = "Use at least 10 characters with a letter, a number and a symbol."


def hash_password(password: str) -> str:
    return _hasher.hash(password)


def verify_password(password: str, password_hash: str) -> bool:
    try:
        return _hasher.verify(password_hash, password)
    except (VerificationError, InvalidHashError):
        return False


def check_password_rule(password: str) -> str | None:
    """Returns a message a person can read, or None when the password is fine."""
    if (
        len(password) < 10
        or not re.search(r"[A-Za-z]", password)
        or not re.search(r"\d", password)
        or not re.search(r"[^A-Za-z0-9]", password)
    ):
        return PASSWORD_RULE
    return None


def normalize_email(email: str) -> str:
    return email.strip().lower()


def new_token() -> str:
    return secrets.token_urlsafe(32)


def sha256(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def temp_password() -> str:
    """Meets the password rule; the user must change it on next sign-in."""
    return f"Nj-{secrets.token_urlsafe(9)}-{secrets.randbelow(90) + 10}"

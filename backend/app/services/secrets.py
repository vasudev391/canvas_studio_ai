"""Encrypts model-server API keys at rest (Fernet)."""

import base64
import hashlib

from cryptography.fernet import Fernet, InvalidToken


def _fernet(secret: str) -> Fernet:
    try:
        return Fernet(secret.encode())
    except ValueError:
        # Not a Fernet key: derive one from the secret (e.g. JWT_SECRET).
        return Fernet(base64.urlsafe_b64encode(hashlib.sha256(secret.encode()).digest()))


def encrypt(value: str, secret: str) -> str:
    return _fernet(secret).encrypt(value.encode()).decode() if value else ""


def decrypt(value: str, secret: str) -> str:
    if not value:
        return ""
    try:
        return _fernet(secret).decrypt(value.encode()).decode()
    except InvalidToken:
        return ""

import hashlib
import hmac
import os
import secrets
from typing import Tuple

from fastapi import Header, HTTPException

API_KEY = os.getenv("API_KEY", "nongtro-iot-secret-key")


def verify_api_key(x_api_key: str = Header(...)):
    if not hmac.compare_digest(x_api_key, API_KEY):
        raise HTTPException(status_code=401, detail="Invalid API Key")
    return x_api_key


def hash_device_token(raw_token: str) -> str:
    return hashlib.sha256(raw_token.encode("utf-8")).hexdigest()


def generate_device_token() -> Tuple[str, str, str]:
    raw_token = f"ntdev_{secrets.token_urlsafe(24)}"
    return raw_token, hash_device_token(raw_token), raw_token[:12]


def verify_device_token_digest(raw_token: str, expected_hash: str) -> bool:
    if not raw_token or not expected_hash:
        return False
    return hmac.compare_digest(hash_device_token(raw_token), expected_hash)
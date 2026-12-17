import base64
import io
import os
import uuid
from minio import Minio

MINIO_ENDPOINT = os.getenv("MINIO_ENDPOINT", "minio:9000")
MINIO_ACCESS_KEY = os.getenv("MINIO_ACCESS_KEY", "admin")
MINIO_SECRET_KEY = os.getenv("MINIO_SECRET_KEY", "password123")
FIELD_LOG_BUCKET = "field-logs"

minio_client = Minio(
    MINIO_ENDPOINT,
    access_key=MINIO_ACCESS_KEY,
    secret_key=MINIO_SECRET_KEY,
    secure=False,
)


def ensure_bucket(bucket_name: str = FIELD_LOG_BUCKET):
    if not minio_client.bucket_exists(bucket_name):
        minio_client.make_bucket(bucket_name)


def upload_base64_field_image(data_url: str, zone_id: int) -> str:
    """Giải mã ảnh nén (<500KB) từ client và lưu bền vững vào MinIO S3."""
    ensure_bucket(FIELD_LOG_BUCKET)
    raw = data_url.strip()
    ext = "jpg"
    content_type = "image/jpeg"

    if raw.startswith("data:") and "," in raw:
        header, raw = raw.split(",", 1)
        if "image/png" in header:
            ext = "png"
            content_type = "image/png"
        elif "image/webp" in header:
            ext = "webp"
            content_type = "image/webp"

    img_bytes = base64.b64decode(raw)
    object_name = f"zone_{zone_id}/{uuid.uuid4().hex}.{ext}"

    minio_client.put_object(
        bucket_name=FIELD_LOG_BUCKET,
        object_name=object_name,
        data=io.BytesIO(img_bytes),
        length=len(img_bytes),
        content_type=content_type,
    )
    return f"/api/v1/field-logs/images/{FIELD_LOG_BUCKET}/{object_name}"
import base64
import io
import json
import os
import uuid
from datetime import datetime
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import StreamingResponse
from minio import Minio
from minio.error import S3Error
from pydantic import BaseModel, Field
from sqlalchemy import String
from sqlalchemy.orm import Session

from app.database import SessionLocal
from app.models import FarmZone, FieldLog, MaterialItemModel, TelemetryRecord
from app.security import verify_api_key

router = APIRouter()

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


class TelemetryPayload(BaseModel):
    zone_id: int
    node_id: str = "NODE-01"
    soil_moisture: float
    temp: float
    recorded_at: Optional[str] = None


class CaretakerAssignPayload(BaseModel):
    requester_id: int
    requester_role: str = ""
    caretaker_id: int
    assign: bool = True


class FieldLogPayload(BaseModel):
    id: Optional[str] = None
    zone_id: int
    zone_name: str = ""
    author_id: Optional[int] = 1
    author_name: str = "Người chăm sóc"
    note: str = ""
    image_data_urls: List[str] = Field(default_factory=list)
    image_data_url: Optional[str] = None
    is_confirmed: bool = True
    created_at: Optional[str] = None
    is_pending_sync: Optional[bool] = False


class MaterialImportPayload(BaseModel):
    name: str
    category: str = "Phân bón"
    spec_unit: str
    ref_price: Optional[float] = None
    composition: str = ""
    usage_guide: str = ""
    source_name: str = ""
    source_url: str = ""
    verified_at: str = ""
    is_approved: bool = True


class AIQueryPayload(BaseModel):
    query: str
    user_id: int = 1


def upload_base64_field_image(data_url: str, zone_id: int) -> str:
    if not minio_client.bucket_exists(FIELD_LOG_BUCKET):
        minio_client.make_bucket(FIELD_LOG_BUCKET)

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


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def _parse_json_list(raw: str) -> list:
    try:
        data = json.loads(raw or "[]")
        return data if isinstance(data, list) else []
    except Exception:
        return []


def _can_access_zone(zone: FarmZone, user_id: int, role: str = "") -> bool:
    if role == "coopManager" or user_id == 3:
        return True
    if zone.owner_id == user_id:
        return True
    assigned = _parse_json_list(zone.assigned_caretaker_ids)
    return user_id in assigned


@router.post("/telemetry", tags=["Telemetry"])
def receive_telemetry(
    data: TelemetryPayload,
    db: Session = Depends(get_db),
    _: str = Depends(verify_api_key),
):
    record = TelemetryRecord(
        zone_id=data.zone_id,
        node_id=data.node_id,
        soil_moisture=data.soil_moisture,
        temperature=data.temp,
    )
    db.add(record)

    zone = db.query(FarmZone).filter(FarmZone.id == data.zone_id).first()
    if zone:
        zone.soil_moisture = data.soil_moisture
        zone.temperature = data.temp
        zone.recorded_at = datetime.utcnow()
        if data.soil_moisture < zone.moisture_min or data.soil_moisture > zone.moisture_max:
            zone.is_confirmed = False

    db.commit()
    db.refresh(record)
    return {"status": "success", "telemetry_id": record.id}


@router.get("/zones/{zone_id}/status", tags=["Zones & RBAC"])
def get_zone_status(
    zone_id: int,
    user_id: int,
    role: str = "",
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vực canh tác")

    if not _can_access_zone(zone, user_id, role):
        raise HTTPException(
            status_code=403,
            detail="Tài khoản không có quyền truy cập dữ liệu khu vực này.",
        )

    return {
        "id": zone.id,
        "owner_id": zone.owner_id,
        "name": zone.name,
        "crop_type": zone.crop_type,
        "node_id": zone.node_id,
        "soil_moisture": zone.soil_moisture,
        "temperature": zone.temperature,
        "moisture_min": zone.moisture_min,
        "moisture_max": zone.moisture_max,
        "is_confirmed": zone.is_confirmed,
        "assigned_caretaker_ids": _parse_json_list(zone.assigned_caretaker_ids),
    }


@router.post("/zones/{zone_id}/assign-caretaker", tags=["Zones & RBAC"])
def assign_caretaker(
    zone_id: int,
    req: CaretakerAssignPayload,
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vực canh tác")

    if req.requester_role != "coopManager" and zone.owner_id != req.requester_id:
        raise HTTPException(
            status_code=403,
            detail="Chỉ Chủ nông hộ sở hữu khu vực hoặc Quản lý HTX mới được phân quyền chăm sóc.",
        )

    assigned = set(_parse_json_list(zone.assigned_caretaker_ids))
    if req.assign:
        assigned.add(req.caretaker_id)
    else:
        assigned.discard(req.caretaker_id)

    zone.assigned_caretaker_ids = json.dumps(sorted(list(assigned)))
    db.commit()
    return {
        "status": "success",
        "zone_id": zone.id,
        "assigned_caretaker_ids": sorted(list(assigned)),
    }


@router.post("/field-logs", tags=["Field Logs"])
def create_field_log(payload: FieldLogPayload, db: Session = Depends(get_db)):
    raw_images = list(payload.image_data_urls or [])
    if payload.image_data_url and payload.image_data_url not in raw_images:
        raw_images.append(payload.image_data_url)

    stored_urls: List[str] = []
    for raw_img in raw_images:
        if raw_img.startswith("/api/"):
            stored_urls.append(raw_img)
        elif raw_img.strip():
            minio_url = upload_base64_field_image(raw_img, payload.zone_id)
            stored_urls.append(minio_url)

    cols = {c.name: c for c in FieldLog.__table__.columns}
    log_id_str = payload.id or f"LOG-{int(datetime.utcnow().timestamp() * 1000)}"

    if "id" in cols and isinstance(cols["id"].type, String):
        existing = db.query(FieldLog).filter(FieldLog.id == log_id_str).first()
        if existing:
            return {"status": "already_synced", "id": existing.id, "image_urls": stored_urls}

    log_kwargs = {}
    if "id" in cols and isinstance(cols["id"].type, String):
        log_kwargs["id"] = log_id_str
    if "zone_id" in cols:
        log_kwargs["zone_id"] = payload.zone_id
    if "zone_name" in cols:
        log_kwargs["zone_name"] = payload.zone_name
    if "author_id" in cols:
        log_kwargs["author_id"] = payload.author_id or 1
    if "author_name" in cols:
        log_kwargs["author_name"] = payload.author_name
    if "note" in cols:
        log_kwargs["note"] = payload.note
    if "image_urls" in cols:
        log_kwargs["image_urls"] = json.dumps(stored_urls)
    if "image_url" in cols:
        log_kwargs["image_url"] = stored_urls[0] if stored_urls else None
    if "is_confirmed" in cols:
        log_kwargs["is_confirmed"] = payload.is_confirmed

    entry = FieldLog(**log_kwargs)
    db.add(entry)

    if payload.is_confirmed:
        zone = db.query(FarmZone).filter(FarmZone.id == payload.zone_id).first()
        if zone:
            zone.is_confirmed = True

    db.commit()
    return {"status": "success", "id": log_id_str, "image_urls": stored_urls}


@router.get("/field-logs/images/{bucket_name}/{object_name:path}", tags=["Field Logs"])
def get_field_log_image(bucket_name: str, object_name: str):
    try:
        response = minio_client.get_object(bucket_name, object_name)
        image_bytes = io.BytesIO(response.read())
        response.close()
        response.release_conn()
        media_type = "image/png" if object_name.lower().endswith(".png") else "image/jpeg"
        return StreamingResponse(image_bytes, media_type=media_type)
    except S3Error as e:
        raise HTTPException(status_code=404, detail=f"Không tìm thấy ảnh trên MinIO: {str(e)}")


@router.post("/supplies/import", tags=["Materials ETL"])
def import_standardized_supplies(
    items: List[MaterialImportPayload],
    db: Session = Depends(get_db),
):
    inserted = 0
    for item in items:
        exists = (
            db.query(MaterialItemModel)
            .filter(
                MaterialItemModel.name == item.name.strip(),
                MaterialItemModel.spec_unit == item.spec_unit.strip(),
            )
            .first()
        )
        if exists:
            exists.ref_price = item.ref_price
            exists.composition = item.composition
            exists.usage_guide = item.usage_guide
            exists.source_name = item.source_name
            exists.source_url = item.source_url
            exists.verified_at = item.verified_at
        else:
            db.add(MaterialItemModel(**item.model_dump()))
            inserted += 1
    db.commit()
    return {"status": "success", "imported_count": inserted, "total_received": len(items)}


@router.post("/ai/query", tags=["Grounded AI"])
def query_grounded_ai(req: AIQueryPayload, db: Session = Depends(get_db)):
    q = req.query.lower().strip()

    if any(k in q for k in ["pha bao nhiêu", "liều lượng", "thuốc bvtv", "thuốc sâu", "ml cho", "phun thuốc"]):
        return {
            "refused": True,
            "answer": (
                "Nông Trợ AI từ chối chỉ định liều lượng pha chế thuốc Bảo vệ thực vật hoặc hóa chất nông nghiệp "
                "để đảm bảo an toàn canh tác. Vui lòng tuân thủ hướng dẫn trên nhãn bao bì nhà sản xuất hoặc tham vấn cán bộ khuyến nông."
            ),
            "source_name": "Quy tắc an toàn Nông Trợ AI",
            "verified_at": "2026",
        }

    if any(k in q for k in ["độ ẩm", "nhiệt độ", "cảm biến", "tưới", "khu"]):
        zones = db.query(FarmZone).all()
        accessible = [z for z in zones if _can_access_zone(z, req.user_id)]
        if accessible:
            lines = []
            for z in accessible:
                state = "Thiếu ẩm (cần kiểm tra)" if z.soil_moisture < z.moisture_min else "Ổn định"
                lines.append(
                    f"• {z.name}: Độ ẩm đất {z.soil_moisture:.1f}% (chuẩn {int(z.moisture_min)}–{int(z.moisture_max)}%), "
                    f"nhiệt độ {z.temperature:.1f}°C – {state}"
                )
            return {
                "refused": False,
                "answer": "Dữ liệu cảm biến độ ẩm đất tại các khu vực của bạn:\n" + "\n".join(lines),
                "source_name": "Hệ thống cảm biến IoT nội bộ Nông Trợ AI",
                "verified_at": "Thời gian thực",
            }

    materials = db.query(MaterialItemModel).filter(MaterialItemModel.is_approved == True).all()
    for m in materials:
        if any(token in m.name.lower() for token in q.split() if len(token) > 3):
            price_str = f"{int(m.ref_price):,}đ / {m.spec_unit}" if m.ref_price else f"Giá chưa công bố ({m.spec_unit})"
            return {
                "refused": False,
                "answer": (
                    f"• Vật tư: {m.name}\n"
                    f"• Quy cách & Giá tham khảo: {price_str}\n"
                    f"• Thành phần: {m.composition}\n"
                    f"• Hướng dẫn sử dụng: {m.usage_guide}"
                ),
                "source_name": m.source_name,
                "verified_at": m.verified_at,
            }

    return {
        "refused": True,
        "answer": (
            "Thông tin bạn hỏi hiện chưa có trong kho dữ liệu vật tư đã xác minh của Nông Trợ AI. "
            "Hệ thống không cung cấp số liệu ước đoán chưa kiểm chứng."
        ),
        "source_name": "Kho vật tư chuẩn hóa Nông Trợ AI",
        "verified_at": "11/2026",
    }
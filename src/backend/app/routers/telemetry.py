import base64
import binascii
import io
import json
import os
import re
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
from app.models import FarmZone, FieldLog, MaterialItemModel, TelemetryRecord, UserAccount
from app.routers.auth_billing import get_current_user, user_can_access_zone
from app.security import verify_api_key

router = APIRouter()

MINIO_ENDPOINT = os.getenv("MINIO_ENDPOINT", "minio:9000")
MINIO_ACCESS_KEY = os.getenv("MINIO_ACCESS_KEY", "admin")
MINIO_SECRET_KEY = os.getenv("MINIO_SECRET_KEY", "password123")
FIELD_LOG_BUCKET = "field-logs"

GENERIC_MATERIAL_WORDS = {
    "phân", "phan", "bón", "bon", "giá", "gia", "quy", "cách", "cach",
    "bao", "nhiêu", "nhieu", "loại", "loai", "hạt", "hat", "giống", "giong",
    "hữu", "huu", "cơ", "co", "cây", "cay", "trồng", "trong", "cho", "của",
    "với", "nào", "được", "cần", "mua", "gói", "chai", "nhà", "công", "dụng",
    "thành", "phần", "tham", "khảo", "thuốc", "thuoc",
}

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
    caretaker_id: int
    assign: bool = True


class FieldLogPayload(BaseModel):
    id: Optional[str] = None
    zone_id: int
    zone_name: str = ""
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


def _format_vnd(amount: float) -> str:
    return f"{int(round(amount)):,}".replace(",", ".") + "đ"


def _parse_json_list(raw: Optional[str]) -> list:
    try:
        data = json.loads(raw or "[]")
        return data if isinstance(data, list) else []
    except Exception:
        return []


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

    try:
        img_bytes = base64.b64decode(raw, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(
            status_code=400,
            detail="Hình ảnh tải lên không hợp lệ. Vui lòng chọn lại ảnh.",
        )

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


def _zone_status_text(zone: FarmZone) -> str:
    if zone.recorded_at is None:
        return "Chưa có dữ liệu cảm biến"
    delay_minutes = max(0, int((datetime.utcnow() - zone.recorded_at).total_seconds() // 60))
    if delay_minutes > 60:
        return "Số liệu chưa cập nhật"
    if zone.soil_moisture < zone.moisture_min and not zone.is_confirmed:
        return "Thiếu ẩm – cần tưới kiểm tra"
    if zone.soil_moisture > zone.moisture_max and not zone.is_confirmed:
        return "Ẩm cao – cần kiểm tra thoát nước"
    if (zone.soil_moisture < zone.moisture_min or zone.soil_moisture > zone.moisture_max) and zone.is_confirmed:
        return "Đã kiểm tra hiện trường"
    return "Ổn định"


@router.post("/telemetry", tags=["Telemetry"])
def receive_telemetry(
    data: TelemetryPayload,
    db: Session = Depends(get_db),
    _: str = Depends(verify_api_key),
):
    zone = db.query(FarmZone).filter(FarmZone.id == data.zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")

    record = TelemetryRecord(
        zone_id=data.zone_id,
        node_id=data.node_id,
        soil_moisture=data.soil_moisture,
        temperature=data.temp,
    )
    db.add(record)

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
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")

    if not user_can_access_zone(zone, current_user):
        raise HTTPException(
            status_code=403,
            detail="Bạn chưa được giao phụ trách khu vườn này.",
        )

    delay_minutes = None
    recorded_iso = None
    if zone.recorded_at:
        recorded_iso = zone.recorded_at.isoformat() + "Z"
        delay_minutes = max(0, int((datetime.utcnow() - zone.recorded_at).total_seconds() // 60))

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
        "recorded_at": recorded_iso,
        "delay_minutes": delay_minutes,
        "is_confirmed": zone.is_confirmed,
        "assigned_caretaker_ids": _parse_json_list(zone.assigned_caretaker_ids),
    }


@router.post("/zones/{zone_id}/assign-caretaker", tags=["Zones & RBAC"])
def assign_caretaker(
    zone_id: int,
    req: CaretakerAssignPayload,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")

    if zone.owner_id != current_user.id:
        raise HTTPException(
            status_code=403,
            detail="Chỉ chủ sở hữu khu vườn mới có thể giao người phụ trách.",
        )

    caretaker = (
        db.query(UserAccount)
        .filter(
            UserAccount.id == req.caretaker_id,
            UserAccount.role == "caretaker",
            UserAccount.is_active == True,
        )
        .first()
    )
    if not caretaker:
        raise HTTPException(status_code=404, detail="Không tìm thấy tài khoản nhân công hợp lệ.")

    assigned = set(_parse_json_list(zone.assigned_caretaker_ids))
    if req.assign:
        assigned.add(caretaker.id)
    else:
        assigned.discard(caretaker.id)

    zone.assigned_caretaker_ids = json.dumps(sorted(list(assigned)))
    db.commit()
    return {
        "status": "success",
        "zone_id": zone.id,
        "assigned_caretaker_ids": sorted(list(assigned)),
    }


@router.post("/field-logs", tags=["Field Logs"])
def create_field_log(
    payload: FieldLogPayload,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == payload.zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")
    if not user_can_access_zone(zone, current_user):
        raise HTTPException(
            status_code=403,
            detail="Bạn chưa được giao phụ trách khu vườn này.",
        )

    cols = {c.name: c for c in FieldLog.__table__.columns}
    log_id_str = payload.id or f"LOG-{int(datetime.utcnow().timestamp() * 1000)}"

    if "id" in cols and isinstance(cols["id"].type, String):
        existing = db.query(FieldLog).filter(FieldLog.id == log_id_str).first()
        if existing:
            saved_urls = _parse_json_list(getattr(existing, "image_urls", "[]"))
            return {"status": "already_synced", "id": existing.id, "image_urls": saved_urls}

    raw_images = list(payload.image_data_urls or [])
    if payload.image_data_url and payload.image_data_url not in raw_images:
        raw_images.append(payload.image_data_url)

    if not payload.note.strip() and not raw_images:
        raise HTTPException(
            status_code=400,
            detail="Vui lòng nhập ghi chú hoặc đính kèm ít nhất 1 ảnh.",
        )

    stored_urls: List[str] = []
    for raw_img in raw_images:
        if raw_img.startswith("/api/"):
            stored_urls.append(raw_img)
        elif raw_img.strip():
            minio_url = upload_base64_field_image(raw_img, payload.zone_id)
            stored_urls.append(minio_url)

    log_kwargs = {}
    if "id" in cols and isinstance(cols["id"].type, String):
        log_kwargs["id"] = log_id_str
    if "zone_id" in cols:
        log_kwargs["zone_id"] = zone.id
    if "zone_name" in cols:
        log_kwargs["zone_name"] = zone.name
    if "author_id" in cols:
        log_kwargs["author_id"] = current_user.id
    if "author_name" in cols:
        log_kwargs["author_name"] = current_user.full_name
    if "note" in cols:
        log_kwargs["note"] = payload.note.strip()
    if "image_urls" in cols:
        log_kwargs["image_urls"] = json.dumps(stored_urls)
    if "image_url" in cols:
        log_kwargs["image_url"] = stored_urls[0] if stored_urls else None
    if "is_confirmed" in cols:
        log_kwargs["is_confirmed"] = payload.is_confirmed

    entry = FieldLog(**log_kwargs)
    db.add(entry)

    if payload.is_confirmed:
        zone.is_confirmed = True

    db.commit()
    return {"status": "success", "id": log_id_str, "image_urls": stored_urls}


@router.get("/field-logs/images/{bucket_name}/{object_name:path}", tags=["Field Logs"])
def get_field_log_image(bucket_name: str, object_name: str):
    if bucket_name != FIELD_LOG_BUCKET or ".." in object_name or object_name.startswith("/"):
        raise HTTPException(status_code=404, detail="Không tìm thấy hình ảnh báo cáo.")
    try:
        response = minio_client.get_object(bucket_name, object_name)
        image_bytes = io.BytesIO(response.read())
        response.close()
        response.release_conn()
        low = object_name.lower()
        if low.endswith(".png"):
            media_type = "image/png"
        elif low.endswith(".webp"):
            media_type = "image/webp"
        else:
            media_type = "image/jpeg"
        return StreamingResponse(image_bytes, media_type=media_type)
    except S3Error:
        raise HTTPException(status_code=404, detail="Không tìm thấy hình ảnh báo cáo.")


@router.post("/supplies/import", tags=["Materials ETL"])
def import_standardized_supplies(
    items: List[MaterialImportPayload],
    db: Session = Depends(get_db),
    _: str = Depends(verify_api_key),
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
def query_grounded_ai(
    req: AIQueryPayload,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if current_user.role not in ("farmer", "coopManager"):
        raise HTTPException(
            status_code=403,
            detail="Tính năng hỏi nhanh chỉ dành cho Chủ nông hộ và Quản lý Hợp tác xã.",
        )

    q = req.query.lower().strip()

    if any(k in q for k in ["pha bao nhiêu", "liều lượng", "thuốc bvtv", "thuốc sâu", "ml cho", "phun thuốc"]):
        return {
            "refused": True,
            "answer": (
                "Trợ lý không tự ý chỉ định liều lượng pha thuốc bảo vệ thực vật để đảm bảo an toàn canh tác. "
                "Vui lòng làm theo nhãn bao bì nhà sản xuất hoặc hỏi cán bộ khuyến nông."
            ),
            "source_name": "Quy tắc an toàn Nông Trợ AI",
            "source_url": "",
            "verified_at": "2026",
        }

    if any(k in q for k in ["độ ẩm", "nhiệt độ", "cảnh báo", "tưới", "khu", "tình trạng vườn"]):
        zones = db.query(FarmZone).all()
        accessible = [z for z in zones if user_can_access_zone(z, current_user)]
        if accessible:
            specific = [
                z for z in accessible if z.name.lower().split("–")[0].strip() in q
            ]
            targets = specific if specific else accessible
            lines = []
            for z in targets:
                if z.recorded_at is None:
                    lines.append(f"• {z.name}: Chưa có dữ liệu cảm biến.")
                else:
                    lines.append(
                        f"• {z.name}: Độ ẩm đất {z.soil_moisture:.1f}% (mức phù hợp {int(z.moisture_min)}–{int(z.moisture_max)}%), "
                        f"nhiệt độ {z.temperature:.1f}°C → {_zone_status_text(z)}"
                    )
            return {
                "refused": False,
                "answer": "Tình trạng độ ẩm đất hiện tại:\n" + "\n".join(lines),
                "source_name": "Thiết bị đo tại vườn Nông Trợ AI",
                "source_url": "",
                "verified_at": "Cập nhật gần nhất",
            }
        return {
            "refused": True,
            "answer": "Tài khoản của bạn hiện chưa có khu vườn nào.",
            "source_name": "Thông tin khu vườn Nông Trợ AI",
            "source_url": "",
            "verified_at": "Thời gian thực",
        }

    tokens = [
        t for t in re.split(r"[^\w\-]+", q)
        if len(t) >= 2 and t not in GENERIC_MATERIAL_WORDS
    ]

    materials = db.query(MaterialItemModel).filter(MaterialItemModel.is_approved == True).all()
    best_match = None
    best_score = 0
    for m in materials:
        name_low = m.name.lower()
        score = 0
        for tok in tokens:
            if tok in name_low:
                score += 3 if any(ch.isdigit() for ch in tok) else 1
        if score > best_score:
            best_score = score
            best_match = m

    if best_match and best_score >= 2:
        price_str = (
            f"{_format_vnd(best_match.ref_price)} / {best_match.spec_unit}"
            if best_match.ref_price
            else f"Giá chưa công bố ({best_match.spec_unit})"
        )
        return {
            "refused": False,
            "answer": (
                f"• Vật tư: {best_match.name}\n"
                f"• Quy cách & Giá tham khảo: {price_str}\n"
                f"• Thành phần: {best_match.composition}\n"
                f"• Công dụng tham khảo: {best_match.usage_guide}"
            ),
            "source_name": best_match.source_name,
            "source_url": best_match.source_url or "",
            "verified_at": best_match.verified_at,
        }

    return {
        "refused": True,
        "answer": (
            "Thông tin bạn hỏi hiện chưa có trong kho vật tư đã kiểm duyệt của Nông Trợ AI. "
            "Hệ thống không đưa ra giá hoặc thông số ước đoán chưa xác minh."
        ),
        "source_name": "Kho vật tư đã xác minh Nông Trợ AI",
        "source_url": "",
        "verified_at": "11/2026",
    }
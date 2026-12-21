import base64
import binascii
import hmac
import io
import json
import os
import re
import uuid
from datetime import datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from fastapi.responses import StreamingResponse
from minio import Minio
from minio.error import S3Error
from pydantic import BaseModel, Field
from sqlalchemy import String
from sqlalchemy.orm import Session

from app.database import SessionLocal
from app.models import FarmZone, FieldLog, MaterialItemModel, TelemetryRecord, UserAccount
from app.routers.auth_billing import get_current_user, user_can_access_zone
from app.security import API_KEY, generate_device_token, verify_api_key, verify_device_token_digest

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
    battery_pct: Optional[int] = None
    source_type: Optional[str] = None  # iot_device | simulator
    recorded_at: Optional[str] = None


class ManualReadingPayload(BaseModel):
    soil_moisture: float
    temp: Optional[float] = None
    note: str = ""


class DeviceTokenPayload(BaseModel):
    node_id: Optional[str] = None


class DemoModePayload(BaseModel):
    enabled: bool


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


def _source_label_vi(source_type: Optional[str]) -> str:
    return {
        "iot_device": "Cảm biến thật",
        "simulator": "Dữ liệu mô phỏng",
        "manual_input": "Nhập tay",
        "none": "Chưa gắn cảm biến",
    }.get(source_type or "none", "Chưa gắn cảm biến")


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
    src = zone.source_type or "none"
    if src == "none" or zone.recorded_at is None:
        return "Chưa gắn cảm biến"
    delay_minutes = max(0, int((datetime.utcnow() - zone.recorded_at).total_seconds() // 60))
    stale_limit = 1440 if src == "manual_input" else 60
    if delay_minutes > stale_limit:
        return "Số liệu nhập tay đã cũ (>24h)" if src == "manual_input" else "Mất tín hiệu / số liệu cũ"
    moisture = zone.soil_moisture
    if moisture is None:
        return "Chưa có số liệu độ ẩm"
    if moisture < zone.moisture_min and not zone.is_confirmed:
        return "Thiếu ẩm – cần tưới kiểm tra"
    if moisture > zone.moisture_max and not zone.is_confirmed:
        return "Ẩm cao – cần kiểm tra thoát nước"
    if (moisture < zone.moisture_min or moisture > zone.moisture_max) and zone.is_confirmed:
        return "Đã kiểm tra hiện trường"
    return "Ổn định"


def _parse_iso_utc_naive(raw: Optional[str]) -> datetime:
    if not raw:
        return datetime.utcnow()
    try:
        parsed = datetime.fromisoformat(raw.strip().replace("Z", "+00:00"))
        if parsed.tzinfo is not None:
            parsed = parsed.astimezone(timezone.utc).replace(tzinfo=None)
        return parsed
    except ValueError:
        return datetime.utcnow()


@router.post("/telemetry", tags=["Telemetry"])
def receive_telemetry(
    data: TelemetryPayload,
    db: Session = Depends(get_db),
    x_api_key: Optional[str] = Header(default=None),
    x_device_token: Optional[str] = Header(default=None),
):
    zone = db.query(FarmZone).filter(FarmZone.id == data.zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")

    # Xác thực ưu tiên X-Device-Token theo từng thiết bị; tương thích ngược với X-API-Key
    if x_device_token:
        if not zone.device_token_hash or not verify_device_token_digest(
            x_device_token.strip(), zone.device_token_hash
        ):
            raise HTTPException(status_code=401, detail="Device token không hợp lệ hoặc đã bị thu hồi.")
        if data.node_id.strip() != zone.node_id.strip():
            raise HTTPException(
                status_code=403,
                detail=f"Mã thiết bị ({data.node_id}) không khớp với khu vườn ({zone.node_id}).",
            )
        auth_mode = "device_token"
    elif x_api_key:
        if not hmac.compare_digest(x_api_key, API_KEY):
            raise HTTPException(status_code=401, detail="Invalid API Key")
        auth_mode = "api_key"
    else:
        raise HTTPException(
            status_code=401,
            detail="Thiếu header xác thực X-Device-Token hoặc X-API-Key.",
        )

    if not (0.0 <= data.soil_moisture <= 100.0):
        raise HTTPException(status_code=400, detail="Độ ẩm đất phải nằm trong khoảng 0–100%.")
    if not (-20.0 <= data.temp <= 80.0):
        raise HTTPException(status_code=400, detail="Nhiệt độ không hợp lệ (-20 đến 80°C).")
    if data.battery_pct is not None and not (0 <= data.battery_pct <= 100):
        raise HTTPException(status_code=400, detail="Mức pin phải nằm trong khoảng 0–100%.")

    raw_src = (data.source_type or "").strip().lower()
    if raw_src in ("iot_device", "simulator"):
        source_type = raw_src
    elif raw_src == "":
        source_type = "iot_device" if auth_mode == "device_token" else "simulator"
    else:
        raise HTTPException(
            status_code=400,
            detail="source_type phải là 'iot_device' hoặc 'simulator'.",
        )

    recorded_dt = _parse_iso_utc_naive(data.recorded_at)
    now_dt = datetime.utcnow()

    record = TelemetryRecord(
        zone_id=zone.id,
        node_id=data.node_id.strip(),
        soil_moisture=round(data.soil_moisture, 1),
        temperature=round(data.temp, 1),
        source_type=source_type,
        battery_pct=data.battery_pct,
        recorded_at=recorded_dt,
    )
    db.add(record)

    zone.soil_moisture = round(data.soil_moisture, 1)
    zone.temperature = round(data.temp, 1)
    zone.source_type = source_type
    zone.recorded_at = recorded_dt
    zone.last_seen_at = now_dt
    if data.battery_pct is not None:
        zone.battery_pct = data.battery_pct
    if zone.soil_moisture < zone.moisture_min or zone.soil_moisture > zone.moisture_max:
        zone.is_confirmed = False

    db.commit()
    db.refresh(record)
    return {
        "status": "success",
        "telemetry_id": record.id,
        "zone_id": zone.id,
        "node_id": record.node_id,
        "source_type": source_type,
        "recorded_at": recorded_dt.isoformat() + "Z",
    }


@router.post("/zones/demo-mode", tags=["Zones & RBAC"])
def toggle_demo_mode(
    req: DemoModePayload,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if current_user.role not in ("farmer", "coopManager"):
        raise HTTPException(
            status_code=403,
            detail="Chỉ Chủ hộ hoặc Quản lý HTX mới có thể bật/tắt dữ liệu mẫu.",
        )

    current_user.demo_mode = bool(req.enabled)
    owned_zones = (
        db.query(FarmZone)
        .filter(FarmZone.owner_id == current_user.id)
        .order_by(FarmZone.id.asc())
        .all()
    )
    now_dt = datetime.utcnow()
    sample_presets = [
        (48.5, 33.2, 86),
        (67.5, 29.4, 92),
        (73.0, 28.1, 78),
        (83.5, 26.8, 64),
    ]
    affected_ids: List[int] = []

    if req.enabled:
        for idx, zone in enumerate(owned_zones):
            # Không ghi đè dữ liệu cảm biến thật hoặc số liệu nhập tay
            if (zone.source_type or "none") not in ("none", "simulator"):
                continue
            moisture, temp, bat = sample_presets[idx % len(sample_presets)]
            zone.soil_moisture = moisture
            zone.temperature = temp
            zone.battery_pct = bat
            zone.source_type = "simulator"
            zone.recorded_at = now_dt
            zone.last_seen_at = now_dt
            zone.is_confirmed = zone.moisture_min <= moisture <= zone.moisture_max
            db.add(
                TelemetryRecord(
                    zone_id=zone.id,
                    node_id=zone.node_id,
                    soil_moisture=moisture,
                    temperature=temp,
                    source_type="simulator",
                    battery_pct=bat,
                    note="Khởi tạo dữ liệu mô phỏng (Demo Mode)",
                    recorded_at=now_dt,
                )
            )
            affected_ids.append(zone.id)
    else:
        for zone in owned_zones:
            if (zone.source_type or "none") == "simulator":
                zone.soil_moisture = 0.0
                zone.temperature = 0.0
                zone.battery_pct = None
                zone.source_type = "none"
                zone.recorded_at = None
                zone.last_seen_at = None
                zone.is_confirmed = False
                affected_ids.append(zone.id)

    db.commit()
    return {
        "status": "success",
        "demo_mode": bool(current_user.demo_mode),
        "affected_zone_ids": affected_ids,
    }


@router.get("/zones/{zone_id}/telemetry", tags=["Telemetry"])
def list_zone_telemetry(
    zone_id: int,
    limit: int = Query(default=30, ge=1, le=200),
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")
    if not user_can_access_zone(zone, current_user):
        raise HTTPException(status_code=403, detail="Bạn chưa được giao phụ trách khu vườn này.")

    rows = (
        db.query(TelemetryRecord)
        .filter(TelemetryRecord.zone_id == zone.id)
        .order_by(TelemetryRecord.recorded_at.desc(), TelemetryRecord.id.desc())
        .limit(limit)
        .all()
    )
    return [
        {
            "id": r.id,
            "zone_id": r.zone_id,
            "node_id": r.node_id,
            "soil_moisture": r.soil_moisture,
            "temperature": r.temperature,
            "source_type": r.source_type or "simulator",
            "source_label": _source_label_vi(r.source_type),
            "battery_pct": r.battery_pct,
            "note": r.note or "",
            "recorded_at": (r.recorded_at.isoformat() + "Z") if r.recorded_at else None,
        }
        for r in rows
    ]


@router.post("/zones/{zone_id}/manual-reading", tags=["Telemetry"])
def record_manual_reading(
    zone_id: int,
    payload: ManualReadingPayload,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")
    if not user_can_access_zone(zone, current_user):
        raise HTTPException(status_code=403, detail="Bạn chưa được giao phụ trách khu vườn này.")

    if not (0.0 <= payload.soil_moisture <= 100.0):
        raise HTTPException(status_code=400, detail="Độ ẩm đất nhập tay phải từ 0 đến 100%.")
    if payload.temp is not None and not (-20.0 <= payload.temp <= 80.0):
        raise HTTPException(status_code=400, detail="Nhiệt độ nhập tay phải từ -20 đến 80°C.")

    now_dt = datetime.utcnow()
    temp_val = round(payload.temp, 1) if payload.temp is not None else round(zone.temperature or 0.0, 1)
    moisture_val = round(payload.soil_moisture, 1)

    record = TelemetryRecord(
        zone_id=zone.id,
        node_id="MANUAL",
        soil_moisture=moisture_val,
        temperature=temp_val,
        source_type="manual_input",
        battery_pct=None,
        note=(payload.note.strip() or f"Nhập tay bởi {current_user.full_name}"),
        recorded_at=now_dt,
    )
    db.add(record)

    zone.soil_moisture = moisture_val
    zone.temperature = temp_val
    zone.source_type = "manual_input"
    zone.battery_pct = None
    zone.recorded_at = now_dt
    zone.last_seen_at = now_dt
    zone.is_confirmed = False if (moisture_val < zone.moisture_min or moisture_val > zone.moisture_max) else True

    db.commit()
    db.refresh(record)
    return {
        "status": "success",
        "telemetry_id": record.id,
        "zone_id": zone.id,
        "source_type": "manual_input",
        "soil_moisture": moisture_val,
        "temperature": temp_val,
        "recorded_at": now_dt.isoformat() + "Z",
    }


@router.post("/zones/{zone_id}/device-token", tags=["Zones & RBAC"])
def pair_device_token(
    zone_id: int,
    payload: DeviceTokenPayload,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")
    if zone.owner_id != current_user.id:
        raise HTTPException(status_code=403, detail="Chỉ chủ sở hữu khu vườn mới được ghép nối thiết bị.")

    if payload.node_id and payload.node_id.strip():
        zone.node_id = payload.node_id.strip()[:50]

    raw_token, token_hash, token_prefix = generate_device_token()
    now_dt = datetime.utcnow()
    zone.device_token_hash = token_hash
    zone.device_token_prefix = token_prefix
    zone.device_paired_at = now_dt
    db.commit()

    return {
        "status": "success",
        "zone_id": zone.id,
        "node_id": zone.node_id,
        "device_token": raw_token,
        "device_token_prefix": token_prefix,
        "device_paired_at": now_dt.isoformat() + "Z",
        "ingest_endpoint": "/api/v1/telemetry",
        "note": "Lưu lại token ngay bây giờ — hệ thống chỉ hiển thị 1 lần để nạp vào ESP32/Wokwi.",
    }


@router.delete("/zones/{zone_id}/device-token", tags=["Zones & RBAC"])
def unpair_device_token(
    zone_id: int,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    zone = db.query(FarmZone).filter(FarmZone.id == zone_id).first()
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vườn.")
    if zone.owner_id != current_user.id:
        raise HTTPException(status_code=403, detail="Chỉ chủ sở hữu khu vườn mới được hủy ghép nối thiết bị.")

    zone.device_token_hash = None
    zone.device_token_prefix = None
    zone.device_paired_at = None
    db.commit()
    return {"status": "success", "zone_id": zone.id, "is_device_paired": False}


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
        raise HTTPException(status_code=403, detail="Bạn chưa được giao phụ trách khu vườn này.")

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
        "last_seen_at": (zone.last_seen_at.isoformat() + "Z") if zone.last_seen_at else None,
        "delay_minutes": delay_minutes,
        "is_confirmed": zone.is_confirmed,
        "source_type": zone.source_type or "none",
        "source_label": _source_label_vi(zone.source_type),
        "battery_pct": zone.battery_pct,
        "is_device_paired": bool(zone.device_token_hash),
        "device_token_prefix": zone.device_token_prefix,
        "device_paired_at": (zone.device_paired_at.isoformat() + "Z") if zone.device_paired_at else None,
        "status_text": _zone_status_text(zone),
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

    if any(k in q for k in ["độ ẩm", "nhiệt độ", "cảnh báo", "tưới", "khu", "tình trạng vườn", "cảm biến", "pin"]):
        zones = db.query(FarmZone).order_by(FarmZone.id.asc()).all()
        accessible = [z for z in zones if user_can_access_zone(z, current_user)]
        if accessible:
            specific = [
                z for z in accessible if z.name.lower().split("–")[0].strip() in q
            ]
            targets = specific if specific else accessible
            lines = []
            for z in targets:
                src = z.source_type or "none"
                if src == "none" or z.recorded_at is None:
                    lines.append(f"• {z.name}: Chưa gắn cảm biến (chưa có số liệu đo).")
                else:
                    bat_str = f", pin {z.battery_pct}%" if z.battery_pct is not None else ""
                    lines.append(
                        f"• {z.name} [{_source_label_vi(src)}]: Độ ẩm đất {z.soil_moisture:.1f}% "
                        f"(mức phù hợp {int(z.moisture_min)}–{int(z.moisture_max)}%), "
                        f"nhiệt độ {z.temperature:.1f}°C{bat_str} → {_zone_status_text(z)}"
                    )
            return {
                "refused": False,
                "answer": "Tình trạng các khu vườn hiện tại:\n" + "\n".join(lines),
                "source_name": "Dữ liệu khu vườn Nông Trợ AI (ghi rõ từng nguồn đo)",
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
        "verified_at": "12/2026",
    }
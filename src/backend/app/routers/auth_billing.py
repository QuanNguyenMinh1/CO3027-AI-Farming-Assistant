import hashlib
import hmac
import json
import os
import re
import secrets
import urllib.parse
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from fastapi.responses import RedirectResponse
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from sqlalchemy import or_
from app.services.supply_crawler import sync_supplies_to_db

from app.database import SessionLocal
from app.models import (
    AuthSession,
    FarmZone,
    FieldLog,
    MaterialItemModel,
    SubscriptionTransaction,
    UserAccount,
)


router = APIRouter()

PBKDF2_ITERATIONS = 200_000
SESSION_DAYS = 30
VN_TZ = timezone(timedelta(hours=7))

VNP_TMN_CODE = os.getenv("VNP_TMN_CODE", "").strip()
VNP_HASH_SECRET = os.getenv("VNP_HASH_SECRET", "").strip()
VNP_URL = os.getenv("VNP_URL", "").strip()
VNP_RETURN_URL = os.getenv("VNP_RETURN_URL", "").strip()
APP_FRONTEND_URL = os.getenv("APP_FRONTEND_URL", "http://localhost:8000").rstrip("/")

PLAN_CATALOG: Dict[str, dict] = {
    "FARMER_99K": {
        "name": "Gói Nông hộ",
        "amount_vnd": 99000,
        "duration_days": 30,
        "max_zones": 2,
    },
    "PROMO_79K": {
        "name": "Gói Ưu đãi Nông hộ (79.000đ)",
        "amount_vnd": 79000,
        "duration_days": 30,
        "max_zones": 2,
    },
    "COOP_499K": {
        "name": "Gói Hợp tác xã",
        "amount_vnd": 499000,
        "duration_days": 30,
        "max_zones": 6,
    },
}

VALID_ROLES = {"farmer", "caretaker", "coopManager"}


class RegisterPayload(BaseModel):
    username: str
    full_name: str
    password: str
    phone: str = ""
    role: str = "farmer"


class LoginPayload(BaseModel):
    username: str
    password: str


class ChangePasswordPayload(BaseModel):
    current_password: str
    new_password: str


class ZoneCreatePayload(BaseModel):
    name: str
    crop_type: str = "Canh tác tổng hợp VietGAP"
    node_id: str
    moisture_min: float = 60.0
    moisture_max: float = 80.0


class VnpayCreatePayload(BaseModel):
    plan_code: str = Field(..., min_length=3, max_length=30)


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def _to_utc_iso(dt: Optional[datetime]) -> Optional[str]:
    if dt is None:
        return None
    if dt.tzinfo is not None:
        return dt.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    return dt.isoformat() + "Z"


def _parse_json_list(raw: Optional[str]) -> list:
    try:
        data = json.loads(raw or "[]")
        return data if isinstance(data, list) else []
    except Exception:
        return []


def _hash_password(password: str) -> str:
    salt = secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac(
        "sha256",
        password.encode("utf-8"),
        bytes.fromhex(salt),
        PBKDF2_ITERATIONS,
    )
    return f"pbkdf2_sha256${PBKDF2_ITERATIONS}${salt}${dk.hex()}"


def _verify_password(password: str, stored_hash: str) -> bool:
    try:
        algo, iters_str, salt_hex, expected_hex = stored_hash.split("$", 3)
        if algo != "pbkdf2_sha256":
            return False
        dk = hashlib.pbkdf2_hmac(
            "sha256",
            password.encode("utf-8"),
            bytes.fromhex(salt_hex),
            int(iters_str),
        )
        return hmac.compare_digest(dk.hex(), expected_hex)
    except Exception:
        return False


def _hash_token(raw_token: str) -> str:
    return hashlib.sha256(raw_token.encode("utf-8")).hexdigest()


def _create_session(db: Session, user_id: int) -> str:
    raw_token = secrets.token_urlsafe(32)
    session = AuthSession(
        token_hash=_hash_token(raw_token),
        user_id=user_id,
        expires_at=datetime.utcnow() + timedelta(days=SESSION_DAYS),
    )
    db.add(session)
    db.commit()
    return raw_token


def _user_max_zones(user: UserAccount) -> int:
    plan = PLAN_CATALOG.get(user.plan_type)
    if plan:
        return int(plan["max_zones"])
    return 2


def _serialize_user(user: UserAccount) -> dict:
    return {
        "id": user.id,
        "username": user.username,
        "full_name": user.full_name,
        "phone": user.phone or "",
        "role": user.role,
        "plan_type": user.plan_type,
        "plan_end_at": _to_utc_iso(user.plan_end_at),
        "max_zones": _user_max_zones(user),
        "demo_mode": bool(getattr(user, "demo_mode", False)),
    }


def _source_label_vi(source_type: Optional[str]) -> str:
    return {
        "iot_device": "Cảm biến thật",
        "simulator": "Dữ liệu mô phỏng",
        "manual_input": "Nhập tay",
        "none": "Chưa gắn cảm biến",
    }.get(source_type or "none", "Chưa gắn cảm biến")


def _zone_status_text_local(zone: FarmZone) -> str:
    src = zone.source_type or "none"
    if src == "none" or zone.recorded_at is None:
        return "Chưa gắn cảm biến"
    delay_minutes = max(
        0, int((datetime.utcnow() - zone.recorded_at).total_seconds() // 60)
    )
    stale_limit = 1440 if src == "manual_input" else 60
    if delay_minutes > stale_limit:
        return (
            "Số liệu nhập tay đã cũ (>24h)"
            if src == "manual_input"
            else "Mất tín hiệu / số liệu cũ"
        )
    if zone.soil_moisture is None:
        return "Chưa có số liệu độ ẩm"
    if zone.soil_moisture < zone.moisture_min and not zone.is_confirmed:
        return "Thiếu ẩm – cần tưới kiểm tra"
    if zone.soil_moisture > zone.moisture_max and not zone.is_confirmed:
        return "Ẩm cao – cần kiểm tra thoát nước"
    if (
        zone.soil_moisture < zone.moisture_min
        or zone.soil_moisture > zone.moisture_max
    ) and zone.is_confirmed:
        return "Đã kiểm tra hiện trường"
    return "Ổn định"


def _serialize_zone(zone: FarmZone) -> dict:
    delay_minutes = None
    if zone.recorded_at is not None:
        delay_minutes = max(
            0, int((datetime.utcnow() - zone.recorded_at).total_seconds() // 60)
        )
    src = zone.source_type or "none"
    return {
        "id": zone.id,
        "owner_id": zone.owner_id,
        "name": zone.name,
        "crop_type": zone.crop_type,
        "node_id": zone.node_id,
        "moisture_min": zone.moisture_min,
        "moisture_max": zone.moisture_max,
        "soil_moisture": None if src == "none" else zone.soil_moisture,
        "temperature": None if src == "none" else zone.temperature,
        "recorded_at": _to_utc_iso(zone.recorded_at),
        "last_seen_at": _to_utc_iso(getattr(zone, "last_seen_at", None)),
        "delay_minutes": delay_minutes,
        "is_confirmed": zone.is_confirmed,
        "source_type": src,
        "source_label": _source_label_vi(src),
        "battery_pct": getattr(zone, "battery_pct", None),
        "is_device_paired": bool(getattr(zone, "device_token_hash", None)),
        "device_token_prefix": getattr(zone, "device_token_prefix", None),
        "device_paired_at": _to_utc_iso(getattr(zone, "device_paired_at", None)),
        "status_text": _zone_status_text_local(zone),
        "assigned_caretaker_ids": _parse_json_list(zone.assigned_caretaker_ids),
    }


def _serialize_tx(tx: SubscriptionTransaction) -> dict:
    return {
        "txn_ref": tx.txn_ref,
        "user_id": tx.user_id,
        "plan_code": tx.plan_code,
        "plan_name": tx.plan_name,
        "amount_vnd": tx.amount_vnd,
        "status": tx.status,
        "is_settled": tx.is_settled,
        "vnp_response_code": tx.vnp_response_code or "",
        "vnp_transaction_no": tx.vnp_transaction_no or "",
        "vnp_bank_code": tx.vnp_bank_code or "",
        "paid_at": _to_utc_iso(tx.paid_at),
        "created_at": _to_utc_iso(tx.created_at),
    }


def user_can_access_zone(zone: FarmZone, user: UserAccount) -> bool:
    if zone.owner_id == user.id:
        return True
    assigned = _parse_json_list(zone.assigned_caretaker_ids)
    return user.id in assigned


def get_current_user(
    authorization: Optional[str] = Header(default=None),
    db: Session = Depends(get_db),
) -> UserAccount:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(
            status_code=401,
            detail="Vui lòng đăng nhập để tiếp tục.",
        )
    raw_token = authorization.split(" ", 1)[1].strip()
    if not raw_token:
        raise HTTPException(status_code=401, detail="Phiên đăng nhập không hợp lệ.")

    token_hash = _hash_token(raw_token)
    session = (
        db.query(AuthSession).filter(AuthSession.token_hash == token_hash).first()
    )
    if not session or session.expires_at < datetime.utcnow():
        if session:
            db.delete(session)
            db.commit()
        raise HTTPException(
            status_code=401,
            detail="Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.",
        )

    user = (
        db.query(UserAccount)
        .filter(UserAccount.id == session.user_id, UserAccount.is_active == True)
        .first()
    )
    if not user:
        raise HTTPException(status_code=401, detail="Tài khoản không còn hiệu lực.")
    return user


def _build_vnpay_hash_data(params: Dict[str, str]) -> str:
    sorted_items = sorted(params.items())
    return "&".join(
        f"{urllib.parse.quote_plus(str(k))}={urllib.parse.quote_plus(str(v))}"
        for k, v in sorted_items
        if v is not None and str(v) != ""
    )


def _sign_vnpay(hash_data: str, secret_key: str) -> str:
    return hmac.new(
        secret_key.encode("utf-8"),
        hash_data.encode("utf-8"),
        hashlib.sha512,
    ).hexdigest()


def _verify_vnpay_signature(query_params: Dict[str, str], secret_key: str) -> bool:
    received_hash = query_params.get("vnp_SecureHash", "")
    if not received_hash or not secret_key:
        return False
    filtered = {
        k: v
        for k, v in query_params.items()
        if k.startswith("vnp_")
        and k not in ("vnp_SecureHash", "vnp_SecureHashType")
        and v != ""
    }
    hash_data = _build_vnpay_hash_data(filtered)
    computed = _sign_vnpay(hash_data, secret_key)
    return hmac.compare_digest(computed.lower(), received_hash.lower())


def _get_client_ip(request: Request) -> str:
    xff = request.headers.get("x-forwarded-for", "")
    if xff:
        first_ip = xff.split(",")[0].strip()
        if re.fullmatch(r"\d{1,3}(\.\d{1,3}){3}", first_ip):
            return first_ip
    host = request.client.host if request.client else ""
    if re.fullmatch(r"\d{1,3}(\.\d{1,3}){3}", host):
        return host
    return "127.0.0.1"


@router.post("/auth/register", tags=["Auth"])
def register(payload: RegisterPayload, db: Session = Depends(get_db)):
    username = payload.username.strip().lower()
    full_name = payload.full_name.strip()
    phone = payload.phone.strip()
    role = payload.role.strip()

    if not re.fullmatch(r"[a-z0-9_.]{3,40}", username):
        raise HTTPException(
            status_code=400,
            detail="Tên tài khoản gồm 3–40 ký tự chữ không dấu, số, dấu chấm hoặc gạch dưới.",
        )
    if len(full_name) < 2:
        raise HTTPException(status_code=400, detail="Vui lòng nhập họ và tên hợp lệ.")
    if len(payload.password) < 6:
        raise HTTPException(status_code=400, detail="Mật khẩu phải có ít nhất 6 ký tự.")
    if phone and not re.fullmatch(r"[0-9+\-\s]{9,15}", phone):
        raise HTTPException(status_code=400, detail="Số điện thoại chưa đúng định dạng.")
    if role not in VALID_ROLES:
        raise HTTPException(status_code=400, detail="Vai trò không hợp lệ.")

    exists = db.query(UserAccount).filter(UserAccount.username == username).first()
    if exists:
        raise HTTPException(
            status_code=409,
            detail="Tên tài khoản đã được sử dụng. Vui lòng chọn tên khác.",
        )

    user = UserAccount(
        username=username,
        full_name=full_name,
        phone=phone or None,
        password_hash=_hash_password(payload.password),
        role=role,
        plan_type="TRIAL_14D",
        plan_end_at=datetime.utcnow() + timedelta(days=14),
        is_active=True,
    )
    db.add(user)
    db.commit()
    db.refresh(user)

    token = _create_session(db, user.id)
    return {"access_token": token, "user": _serialize_user(user)}


@router.post("/auth/login", tags=["Auth"])
def login(payload: LoginPayload, db: Session = Depends(get_db)):
    username = payload.username.strip().lower()
    user = db.query(UserAccount).filter(UserAccount.username == username).first()
    if not user or not user.is_active or not _verify_password(payload.password, user.password_hash):
        raise HTTPException(
            status_code=401,
            detail="Tên tài khoản hoặc mật khẩu chưa đúng.",
        )

    token = _create_session(db, user.id)
    return {"access_token": token, "user": _serialize_user(user)}


@router.get("/auth/me", tags=["Auth"])
def get_me(current_user: UserAccount = Depends(get_current_user)):
    return {"user": _serialize_user(current_user)}


@router.post("/auth/logout", tags=["Auth"])
def logout(
    authorization: Optional[str] = Header(default=None),
    db: Session = Depends(get_db),
):
    if authorization and authorization.startswith("Bearer "):
        raw_token = authorization.split(" ", 1)[1].strip()
        if raw_token:
            token_hash = _hash_token(raw_token)
            db.query(AuthSession).filter(AuthSession.token_hash == token_hash).delete()
            db.commit()
    return {"status": "success"}


@router.put("/auth/change-password", tags=["Auth"])
def change_password(
    payload: ChangePasswordPayload,
    authorization: Optional[str] = Header(default=None),
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not _verify_password(payload.current_password, current_user.password_hash):
        raise HTTPException(status_code=400, detail="Mật khẩu hiện tại chưa đúng.")
    if len(payload.new_password) < 6:
        raise HTTPException(status_code=400, detail="Mật khẩu mới phải có ít nhất 6 ký tự.")

    current_user.password_hash = _hash_password(payload.new_password)

    # Thu hồi các phiên đăng nhập khác để bảo mật
    current_hash = ""
    if authorization and authorization.startswith("Bearer "):
        current_hash = _hash_token(authorization.split(" ", 1)[1].strip())
    q = db.query(AuthSession).filter(AuthSession.user_id == current_user.id)
    if current_hash:
        q = q.filter(AuthSession.token_hash != current_hash)
    q.delete()
    db.commit()
    return {"status": "success"}


@router.get("/zones", tags=["Zones & RBAC"])
def list_my_zones(
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    all_zones = db.query(FarmZone).order_by(FarmZone.id.asc()).all()
    accessible = [z for z in all_zones if user_can_access_zone(z, current_user)]
    return [_serialize_zone(z) for z in accessible]


@router.post("/zones", tags=["Zones & RBAC"])
def create_zone(
    payload: ZoneCreatePayload,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if current_user.role not in ("farmer", "coopManager"):
        raise HTTPException(
            status_code=403,
            detail="Chỉ Chủ nông hộ hoặc Quản lý Hợp tác xã mới tạo được khu vườn.",
        )
    if current_user.plan_end_at and current_user.plan_end_at < datetime.utcnow():
        raise HTTPException(
            status_code=403,
            detail="Gói sử dụng đã hết hạn. Vui lòng gia hạn để thêm khu vườn mới.",
        )

    owned_count = (
        db.query(FarmZone).filter(FarmZone.owner_id == current_user.id).count()
    )
    max_zones = _user_max_zones(current_user)
    if owned_count >= max_zones:
        raise HTTPException(
            status_code=403,
            detail=f"Gói hiện tại hỗ trợ tối đa {max_zones} khu vườn. Vui lòng nâng cấp gói để thêm.",
        )

    name = payload.name.strip()
    node_id = payload.node_id.strip().upper()
    if len(name) < 2 or len(node_id) < 2:
        raise HTTPException(
            status_code=400, detail="Vui lòng nhập đầy đủ tên khu vườn và mã cảm biến."
        )
    if not (0 <= payload.moisture_min < payload.moisture_max <= 100):
        raise HTTPException(
            status_code=400,
            detail="Ngưỡng độ ẩm tối thiểu phải nhỏ hơn tối đa (trong khoảng 0–100%).",
        )

    zone = FarmZone(
        owner_id=current_user.id,
        name=name,
        crop_type=payload.crop_type.strip() or "Canh tác tổng hợp VietGAP",
        node_id=node_id,
        moisture_min=payload.moisture_min,
        moisture_max=payload.moisture_max,
        soil_moisture=None,
        temperature=None,
        recorded_at=None,
        source_type="none",
        is_confirmed=False,
        assigned_caretaker_ids="[]",
    )
    db.add(zone)
    db.commit()
    db.refresh(zone)
    return _serialize_zone(zone)


@router.get("/caretakers", tags=["Zones & RBAC"])
def list_caretakers(
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if current_user.role not in ("farmer", "coopManager"):
        raise HTTPException(status_code=403, detail="Bạn không có quyền xem danh sách nhân công.")
    rows = (
        db.query(UserAccount)
        .filter(UserAccount.role == "caretaker", UserAccount.is_active == True)
        .order_by(UserAccount.full_name.asc())
        .all()
    )
    return [
        {"id": u.id, "username": u.username, "full_name": u.full_name}
        for u in rows
    ]


@router.get("/field-logs", tags=["Field Logs"])
def list_field_logs(
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    all_zones = db.query(FarmZone).all()
    allowed_ids = {z.id for z in all_zones if user_can_access_zone(z, current_user)}
    if not allowed_ids:
        return []
    logs = (
        db.query(FieldLog)
        .filter(FieldLog.zone_id.in_(allowed_ids))
        .order_by(FieldLog.created_at.desc())
        .limit(100)
        .all()
    )
    return [
        {
            "id": l.id,
            "zone_id": l.zone_id,
            "zone_name": l.zone_name,
            "author_id": l.author_id,
            "author_name": l.author_name,
            "note": l.note,
            "image_urls": _parse_json_list(l.image_urls),
            "is_confirmed": l.is_confirmed,
            "created_at": _to_utc_iso(l.created_at),
            "is_pending_sync": False,
        }
        for l in logs
    ]


# @router.get("/supplies", tags=["Materials"])
# def list_approved_supplies(db: Session = Depends(get_db)):
#     rows = (
#         db.query(MaterialItemModel)
#         .filter(MaterialItemModel.is_approved == True)
#         .order_by(MaterialItemModel.id.asc())
#         .all()
#     )
#     return [
#         {
#             "id": m.id,
#             "name": m.name,
#             "category": m.category,
#             "spec_unit": m.spec_unit,
#             "ref_price": m.ref_price,
#             "composition": m.composition,
#             "usage_guide": m.usage_guide,
#             "source_name": m.source_name,
#             "source_url": m.source_url or "",
#             "verified_at": m.verified_at,
#             "is_approved": m.is_approved,
#         }
#         for m in rows
#     ]

@router.get("/supplies", tags=["Materials"])
def list_approved_supplies(
    q: Optional[str] = None,
    category: Optional[str] = None,
    db: Session = Depends(get_db),
):
    query = db.query(MaterialItemModel).filter(MaterialItemModel.is_approved == True)
    if category and category.strip() and category.strip().lower() != "tất cả":
        query = query.filter(MaterialItemModel.category.ilike(f"%{category.strip()}%"))
    if q and q.strip():
        kw = f"%{q.strip()}%"
        query = query.filter(
            or_(
                MaterialItemModel.name.ilike(kw),
                MaterialItemModel.composition.ilike(kw),
                MaterialItemModel.category.ilike(kw),
                MaterialItemModel.source_name.ilike(kw),
            )
        )
    rows = query.order_by(MaterialItemModel.id.asc()).all()
    return [
        {
            "id": m.id,
            "name": m.name,
            "category": m.category,
            "spec_unit": m.spec_unit,
            "ref_price": m.ref_price,
            "composition": m.composition,
            "usage_guide": m.usage_guide,
            "source_name": m.source_name,
            "source_url": m.source_url or "",
            "verified_at": m.verified_at,
            "is_approved": m.is_approved,
        }
        for m in rows
    ]

@router.post("/supplies/crawl", tags=["Materials"])
def trigger_supply_crawl(
    limit: Optional[int] = None,
    db: Session = Depends(get_db),
):
    """Crawl trực tiếp dữ liệu vật tư thật, giá mới nhất và thời điểm lấy dữ liệu (UTC+7)."""
    # Lưu ý: khi deploy production hãy gắn kiểm tra quyền Admin cho endpoint này.
    return sync_supplies_to_db(db, limit_override=limit)


@router.post("/billing/vnpay/create", tags=["Billing"])
def create_vnpay_payment(
    payload: VnpayCreatePayload,
    request: Request,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if current_user.role not in ("farmer", "coopManager"):
        raise HTTPException(
            status_code=403,
            detail="Chỉ Chủ nông hộ hoặc Quản lý Hợp tác xã mới thực hiện thanh toán gói.",
        )

    plan_code = payload.plan_code.strip().upper()
    plan = PLAN_CATALOG.get(plan_code)
    if not plan:
        raise HTTPException(status_code=400, detail="Gói dịch vụ không hợp lệ.")

    if not VNP_TMN_CODE or not VNP_HASH_SECRET or not VNP_URL or not VNP_RETURN_URL:
        raise HTTPException(
            status_code=503,
            detail=(
                "Cổng thanh toán VNPAY chưa được cấu hình trên máy chủ. "
                "Vui lòng bổ sung VNP_TMN_CODE, VNP_HASH_SECRET, VNP_URL và VNP_RETURN_URL."
            ),
        )

    now_vn = datetime.now(VN_TZ)
    txn_ref = f"VNP{now_vn.strftime('%Y%m%d%H%M%S')}{secrets.token_hex(4).upper()}"

    tx = SubscriptionTransaction(
        txn_ref=txn_ref,
        user_id=current_user.id,
        plan_code=plan_code,
        plan_name=plan["name"],
        amount_vnd=int(plan["amount_vnd"]),
        status="PENDING",
        is_settled=False,
    )
    db.add(tx)
    db.commit()
    db.refresh(tx)

    vnp_params = {
        "vnp_Version": "2.1.0",
        "vnp_Command": "pay",
        "vnp_TmnCode": VNP_TMN_CODE,
        "vnp_Amount": str(tx.amount_vnd * 100),
        "vnp_CurrCode": "VND",
        "vnp_TxnRef": tx.txn_ref,
        "vnp_OrderInfo": f"Thanh toan {plan_code} don {tx.txn_ref}",
        "vnp_OrderType": "other",
        "vnp_Locale": "vn",
        "vnp_ReturnUrl": VNP_RETURN_URL,
        "vnp_IpAddr": _get_client_ip(request),
        "vnp_CreateDate": now_vn.strftime("%Y%m%d%H%M%S"),
        "vnp_ExpireDate": (now_vn + timedelta(minutes=15)).strftime("%Y%m%d%H%M%S"),
    }

    hash_data = _build_vnpay_hash_data(vnp_params)
    secure_hash = _sign_vnpay(hash_data, VNP_HASH_SECRET)
    payment_url = f"{VNP_URL}?{hash_data}&vnp_SecureHash={secure_hash}"

    return {
        "txn_ref": tx.txn_ref,
        "payment_url": payment_url,
        "transaction": _serialize_tx(tx),
    }


@router.get("/vnpay/ipn", tags=["Billing"])
def vnpay_ipn(request: Request, db: Session = Depends(get_db)):
    params = dict(request.query_params)
    if not _verify_vnpay_signature(params, VNP_HASH_SECRET):
        return {"RspCode": "97", "Message": "Invalid Checksum"}

    txn_ref = params.get("vnp_TxnRef", "")
    resp_code = params.get("vnp_ResponseCode", "")
    txn_status = params.get("vnp_TransactionStatus", "")
    amount_raw = params.get("vnp_Amount", "0")
    transaction_no = params.get("vnp_TransactionNo", "")
    bank_code = params.get("vnp_BankCode", "")

    try:
        vnp_amount = int(amount_raw)
    except ValueError:
        return {"RspCode": "04", "Message": "Invalid Amount"}

    try:
        tx = (
            db.query(SubscriptionTransaction)
            .filter(SubscriptionTransaction.txn_ref == txn_ref)
            .with_for_update()
            .first()
        )
        if not tx:
            return {"RspCode": "01", "Message": "Order Not Found"}

        if vnp_amount != tx.amount_vnd * 100:
            return {"RspCode": "04", "Message": "Invalid Amount"}

        if tx.is_settled:
            return {"RspCode": "02", "Message": "Order already confirmed"}

        is_paid = resp_code == "00" and txn_status == "00"
        if tx.status in ("CANCELLED", "FAILED") and not is_paid:
            return {"RspCode": "02", "Message": "Order already confirmed"}

        tx.vnp_response_code = resp_code
        tx.vnp_transaction_no = transaction_no
        tx.vnp_bank_code = bank_code

        if is_paid:
            now = datetime.utcnow()
            plan = PLAN_CATALOG.get(tx.plan_code)
            duration_days = int(plan["duration_days"]) if plan else 30

            user = (
                db.query(UserAccount)
                .filter(UserAccount.id == tx.user_id)
                .with_for_update()
                .first()
            )
            if not user:
                db.rollback()
                return {"RspCode": "99", "Message": "User not found"}

            base_date = (
                user.plan_end_at
                if (user.plan_end_at and user.plan_end_at > now and user.plan_type == tx.plan_code)
                else now
            )
            user.plan_type = tx.plan_code
            user.plan_end_at = base_date + timedelta(days=duration_days)

            tx.status = "PAID"
            tx.is_settled = True
            tx.paid_at = now
        elif resp_code == "24":
            tx.status = "CANCELLED"
            tx.is_settled = False
        else:
            tx.status = "FAILED"
            tx.is_settled = False

        db.commit()
        return {"RspCode": "00", "Message": "Confirm Success"}
    except Exception:
        db.rollback()
        return {"RspCode": "99", "Message": "Unknown error"}


@router.get("/vnpay/return", tags=["Billing"])
def vnpay_return(request: Request):
    params = dict(request.query_params)
    if not _verify_vnpay_signature(params, VNP_HASH_SECRET):
        return RedirectResponse(url=f"{APP_FRONTEND_URL}/?payment_error=invalid_signature")

    txn_ref = urllib.parse.quote_plus(params.get("vnp_TxnRef", ""))
    resp_code = urllib.parse.quote_plus(params.get("vnp_ResponseCode", ""))
    return RedirectResponse(
        url=f"{APP_FRONTEND_URL}/?payment_ref={txn_ref}&payment_code={resp_code}"
    )


@router.get("/billing/transactions", tags=["Billing"])
def list_transactions(
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    rows = (
        db.query(SubscriptionTransaction)
        .filter(SubscriptionTransaction.user_id == current_user.id)
        .order_by(SubscriptionTransaction.created_at.desc())
        .all()
    )
    return [_serialize_tx(tx) for tx in rows]


@router.get("/billing/transactions/{txn_ref}", tags=["Billing"])
def get_transaction_detail(
    txn_ref: str,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    tx = (
        db.query(SubscriptionTransaction)
        .filter(
            SubscriptionTransaction.txn_ref == txn_ref,
            SubscriptionTransaction.user_id == current_user.id,
        )
        .first()
    )
    if not tx:
        raise HTTPException(status_code=404, detail="Không tìm thấy giao dịch.")
    return _serialize_tx(tx)


@router.post("/billing/transactions/{txn_ref}/cancel", tags=["Billing"])
def cancel_pending_transaction(
    txn_ref: str,
    current_user: UserAccount = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    tx = (
        db.query(SubscriptionTransaction)
        .filter(
            SubscriptionTransaction.txn_ref == txn_ref,
            SubscriptionTransaction.user_id == current_user.id,
        )
        .with_for_update()
        .first()
    )
    if not tx:
        raise HTTPException(status_code=404, detail="Không tìm thấy giao dịch.")
    if tx.is_settled or tx.status == "PAID":
        raise HTTPException(status_code=409, detail="Giao dịch đã thanh toán thành công, không thể hủy.")
    if tx.status != "PENDING":
        return _serialize_tx(tx)

    tx.status = "CANCELLED"
    tx.is_settled = False
    db.commit()
    db.refresh(tx)
    return _serialize_tx(tx)
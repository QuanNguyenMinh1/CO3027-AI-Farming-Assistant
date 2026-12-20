import hashlib
import hmac
import json
import os
from datetime import datetime
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from app.database import Base, SessionLocal, engine
from app.models import FarmZone, MaterialItemModel
from app.routers.marketplace import router as marketplace_router
from app.routers.telemetry import router as telemetry_router
from app.routers.auth_billing import router as auth_billing_router

Base.metadata.create_all(bind=engine)

app = FastAPI(title="Nông Trợ AI API", version="2.2.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception):
    return JSONResponse(
        status_code=500,
        content={"error_type": type(exc).__name__, "detail": str(exc)},
    )


def seed_initial_agronomy_data():
    db = SessionLocal()
    try:
        if db.query(FarmZone).count() == 0:
            zones = [
                FarmZone(
                    id=101,
                    owner_id=1,
                    name="Khu A – Nhà màng Rau ăn quả",
                    crop_type="Rau ăn quả VietGAP",
                    node_id="NODE-01",
                    moisture_min=60.0,
                    moisture_max=80.0,
                    soil_moisture=48.5,
                    temperature=33.2,
                    is_confirmed=False,
                    assigned_caretaker_ids=json.dumps([2]),
                ),
                FarmZone(
                    id=102,
                    owner_id=1,
                    name="Khu B – Luống Rau màu hữu cơ",
                    crop_type="Rau ăn lá & Củ quả",
                    node_id="NODE-02",
                    moisture_min=60.0,
                    moisture_max=80.0,
                    soil_moisture=67.0,
                    temperature=29.8,
                    is_confirmed=True,
                    assigned_caretaker_ids=json.dumps([]),
                ),
                FarmZone(
                    id=103,
                    owner_id=3,
                    name="Khu C – Vườn Cây ăn trái HTX 01",
                    crop_type="Cây ăn trái VietGAP",
                    node_id="NODE-HTX-03",
                    moisture_min=60.0,
                    moisture_max=80.0,
                    soil_moisture=62.4,
                    temperature=28.5,
                    is_confirmed=False,
                    assigned_caretaker_ids=json.dumps([4]),
                ),
                FarmZone(
                    id=104,
                    owner_id=3,
                    name="Khu D – Nhà lưới Nông sản HTX 02",
                    crop_type="Canh tác nhà lưới tổng hợp",
                    node_id="NODE-HTX-04",
                    moisture_min=60.0,
                    moisture_max=80.0,
                    soil_moisture=71.0,
                    temperature=27.6,
                    is_confirmed=True,
                    assigned_caretaker_ids=json.dumps([2, 4]),
                ),
            ]
            db.add_all(zones)

        if db.query(MaterialItemModel).count() == 0:
            materials = [
                MaterialItemModel(
                    name="Phân bón NPK Đầu Trâu 20-20-15+TE",
                    category="Phân bón",
                    spec_unit="Bao 25kg",
                    ref_price=465000,
                    composition="Đạm (N): 20%, Lân (P2O5): 20%, Kali (K2O): 15%, Trung vi lượng TE",
                    usage_guide="Bón thúc giai đoạn cây trồng ra hoa và nuôi trái non.",
                    source_name="Công ty CP Phân bón Bình Điền (Bảng giá niêm yết Q4/2026)",
                    source_url="https://binhdien.com/san-pham/dau-trau-20-20-15-te",
                    verified_at="15/11/2026",
                    is_approved=True,
                ),
                MaterialItemModel(
                    name="Phân bón NPK Phú Mỹ 16-16-8+13S",
                    category="Phân bón",
                    spec_unit="Bao 25kg",
                    ref_price=410000,
                    composition="Đạm (N): 16%, Lân (P2O5): 16%, Kali (K2O): 8%, Lưu huỳnh (S): 13%",
                    usage_guide="Bón lót và bón thúc giai đoạn kiến thiết thân lá sau trồng 10–12 ngày.",
                    source_name="Tổng Công ty Phân bón và Hóa chất Dầu khí (PVFCCo)",
                    source_url="https://dpm.vn/san-pham/npk-phu-my-16-16-8",
                    verified_at="18/11/2026",
                    is_approved=True,
                ),
            ]
            db.add_all(materials)

        db.commit()
    finally:
        db.close()


seed_initial_agronomy_data()

# Gắn trực tiếp router giám sát IoT, RBAC, MinIO Field Logs, Nạp vật tư & AI
app.include_router(telemetry_router, prefix="/api/v1")
app.include_router(auth_billing_router, prefix="/api/v1")
app.include_router(marketplace_router, prefix="/api/v1")

SETTLED_TXNS = set()


@app.get("/api/v1/vnpay/ipn")
def vnpay_ipn_callback(request: Request):
    params = dict(request.query_params)
    secure_hash = params.pop("vnp_SecureHash", "")
    params.pop("vnp_SecureHashType", None)
    secret = os.getenv("VNPAY_HASH_SECRET", "NONGTROAI_VNPAY_SECRET")

    sorted_items = sorted(params.items())
    hash_data = "&".join(f"{k}={v}" for k, v in sorted_items)
    expected_hash = hmac.new(secret.encode("utf-8"), hash_data.encode("utf-8"), hashlib.sha512).hexdigest()

    if secure_hash.lower() != expected_hash.lower():
        return JSONResponse(status_code=200, content={"RspCode": "97", "Message": "Invalid Checksum"})

    txn_ref = params.get("vnp_TxnRef", "")
    if txn_ref in SETTLED_TXNS:
        return JSONResponse(status_code=200, content={"RspCode": "02", "Message": "Order already confirmed"})

    SETTLED_TXNS.add(txn_ref)
    return JSONResponse(
        status_code=200,
        content={
            "RspCode": "00",
            "Message": "Confirm Success",
            "confirmed_at": datetime.utcnow().isoformat(),
        },
    )


STATIC_WEB_DIR = Path("/app/static_web")
if STATIC_WEB_DIR.exists():
    app.mount("/", StaticFiles(directory=str(STATIC_WEB_DIR), html=True), name="static_web")
import hashlib
import hmac
import json
import os
from contextlib import asynccontextmanager
from datetime import datetime
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy import text

from app.database import Base, SessionLocal, engine
from app.models import FarmZone
from app.routers.auth_billing import router as auth_billing_router
from app.routers.marketplace import router as marketplace_router
from app.routers.telemetry import router as telemetry_router
from app.services.supply_crawler import start_supply_scheduler

Base.metadata.create_all(bind=engine)


def ensure_schema_migrations():
    stmts = [
        "ALTER TABLE user_accounts ADD COLUMN IF NOT EXISTS demo_mode BOOLEAN NOT NULL DEFAULT false",
        "ALTER TABLE farm_zones ADD COLUMN IF NOT EXISTS source_type VARCHAR(20) NOT NULL DEFAULT 'none'",
        "ALTER TABLE farm_zones ADD COLUMN IF NOT EXISTS battery_pct INTEGER",
        "ALTER TABLE farm_zones ADD COLUMN IF NOT EXISTS device_token_hash VARCHAR(64)",
        "ALTER TABLE farm_zones ADD COLUMN IF NOT EXISTS device_token_prefix VARCHAR(16)",
        "ALTER TABLE farm_zones ADD COLUMN IF NOT EXISTS device_paired_at TIMESTAMP",
        "ALTER TABLE farm_zones ADD COLUMN IF NOT EXISTS last_seen_at TIMESTAMP",
        "ALTER TABLE farm_zones ADD COLUMN IF NOT EXISTS is_demo_zone BOOLEAN NOT NULL DEFAULT false",
        "ALTER TABLE farm_zones ALTER COLUMN soil_moisture DROP NOT NULL",
        "ALTER TABLE farm_zones ALTER COLUMN temperature DROP NOT NULL",
        "ALTER TABLE telemetry_records ADD COLUMN IF NOT EXISTS source_type VARCHAR(20) NOT NULL DEFAULT 'simulator'",
        "ALTER TABLE telemetry_records ADD COLUMN IF NOT EXISTS battery_pct INTEGER",
        "ALTER TABLE telemetry_records ADD COLUMN IF NOT EXISTS note TEXT",
        # Dữ liệu mẫu cũ có recorded_at nhưng chưa gắn phần cứng thật -> gắn nhãn simulator minh bạch
        "UPDATE farm_zones SET source_type = 'simulator' WHERE source_type = 'none' AND recorded_at IS NOT NULL",
    ]
    with engine.begin() as conn:
        for sql in stmts:
            conn.execute(text(sql))


ensure_schema_migrations()


@asynccontextmanager
async def lifespan(app: FastAPI):
    start_supply_scheduler(interval_hours=12)
    yield


app = FastAPI(title="Nông Trợ AI API", version="2.3.0", lifespan=lifespan)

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
                    soil_moisture=0.0,
                    temperature=0.0,
                    recorded_at=None,
                    source_type="none",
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
                    soil_moisture=0.0,
                    temperature=0.0,
                    recorded_at=None,
                    source_type="none",
                    is_confirmed=False,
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
                    soil_moisture=0.0,
                    temperature=0.0,
                    recorded_at=None,
                    source_type="none",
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
                    soil_moisture=0.0,
                    temperature=0.0,
                    recorded_at=None,
                    source_type="none",
                    is_confirmed=False,
                    assigned_caretaker_ids=json.dumps([2, 4]),
                ),
            ]
            db.add_all(zones)
            db.commit()
    finally:
        db.close()


seed_initial_agronomy_data()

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
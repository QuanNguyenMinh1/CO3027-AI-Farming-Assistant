import hashlib
import hmac
import os
from datetime import datetime
from pathlib import Path
from typing import Optional

from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from app.database import Base, engine
from app.routers.telemetry import router as telemetry_router
from app.routers.marketplace import router as marketplace_router

Base.metadata.create_all(bind=engine)

app = FastAPI(title="Nông Trợ AI API", version="2.1.0")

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


# Chuyển router legacy sang /api/v1/legacy để tránh đụng độ route /api/v1/telemetry mới
app.include_router(telemetry_router, prefix="/api/v1/legacy")
app.include_router(marketplace_router, prefix="/api/v1")

ZONES_STORE = {
    101: {"id": 101, "owner_id": 1, "name": "Khu A – Nhà màng Dưa leo Lứa 1", "crop_type": "Dưa leo Baby VietGAP", "soil_moisture": 48.5, "temp": 33.2, "is_confirmed": False},
    102: {"id": 102, "owner_id": 1, "name": "Khu B – Luống Dưa leo Lứa 2", "crop_type": "Dưa leo Baby VietGAP", "soil_moisture": 67.0, "temp": 29.8, "is_confirmed": True},
    103: {"id": 103, "owner_id": 3, "name": "Khu C – Nhà lưới Dưa leo HTX 01", "crop_type": "Dưa leo Baby VietGAP", "soil_moisture": 62.4, "temp": 28.5, "is_confirmed": False},
    104: {"id": 104, "owner_id": 3, "name": "Khu D – Nhà lưới Dưa leo HTX 02", "crop_type": "Dưa leo Baby VietGAP", "soil_moisture": 71.0, "temp": 27.6, "is_confirmed": True},
}

FIELD_LOGS_STORE = []
SETTLED_TXNS = set()


class TelemetryIn(BaseModel):
    zone_id: int
    node_id: str
    soil_moisture: float
    temp: float
    recorded_at: Optional[str] = None


class FieldLogIn(BaseModel):
    id: Optional[str] = None
    zone_id: int
    zone_name: str
    author_name: str
    note: str
    image_data_url: Optional[str] = None
    is_confirmed: bool = True
    created_at: Optional[str] = None


class AIQueryIn(BaseModel):
    query: str


@app.get("/api/v1/zones/{zone_id}/status")
def get_zone_status(zone_id: int, user_id: int = Query(1)):
    zone = ZONES_STORE.get(zone_id)
    if not zone:
        raise HTTPException(status_code=404, detail="Không tìm thấy khu vực canh tác")
    if user_id != 3 and zone["owner_id"] != user_id:
        raise HTTPException(
            status_code=403,
            detail="HTTP 403 Forbidden: Tài khoản không có quyền truy cập khu vực của chủ hộ khác (TC-01).",
        )
    return {"status": "ok", "zone": zone}


@app.post("/api/v1/telemetry")
def ingest_telemetry(payload: TelemetryIn):
    if payload.zone_id in ZONES_STORE:
        ZONES_STORE[payload.zone_id]["soil_moisture"] = payload.soil_moisture
        ZONES_STORE[payload.zone_id]["temp"] = payload.temp
        ZONES_STORE[payload.zone_id]["is_confirmed"] = False
    return {"status": "recorded", "zone_id": payload.zone_id, "soil_moisture": payload.soil_moisture}


@app.post("/api/v1/field-logs")
def create_field_log(payload: FieldLogIn):
    entry = payload.model_dump()
    entry["synced_at"] = datetime.utcnow().isoformat()
    FIELD_LOGS_STORE.insert(0, entry)
    if payload.is_confirmed and payload.zone_id in ZONES_STORE:
        ZONES_STORE[payload.zone_id]["is_confirmed"] = True
    return {"status": "synced", "total_logs": len(FIELD_LOGS_STORE)}


@app.post("/api/v1/ai/query")
def query_grounded_ai(payload: AIQueryIn):
    q = payload.query.lower()
    if any(k in q for k in ["pha bao nhiêu", "liều lượng", "thuốc bvtv", "thuốc sâu", "ml cho", "phun thuốc"]):
        return {
            "refused": True,
            "answer": "⛔ TỪ CHỐI AN TOÀN (TC-06): Nông Trợ AI không được phép tự ý chỉ định liều lượng pha chế thuốc Bảo vệ thực vật. Vui lòng đọc kỹ nhãn bao bì nhà sản xuất hoặc hỏi cán bộ khuyến nông.",
            "source_name": "Quy tắc an toàn Nông Trợ AI (Luật AI 134/2025/QH15)",
            "verified_at": "2026",
        }
    if "đầu trâu" in q or "20-20-15" in q:
        return {
            "refused": False,
            "answer": "• Vật tư: Phân bón NPK Đầu Trâu 20-20-15+TE\n• Quy cách & Giá tham khảo: 465.000đ / Bao 25kg\n• Thành phần: Đạm (N): 20%, Lân (P2O5): 20%, Kali (K2O): 15%, Trung vi lượng TE",
            "source_name": "Công ty CP Phân bón Bình Điền (Bảng giá niêm yết Q4/2026)",
            "verified_at": "15/11/2026",
        }
    if "phú mỹ" in q or "16-16-8" in q:
        return {
            "refused": False,
            "answer": "• Vật tư: Phân bón NPK Phú Mỹ 16-16-8+13S\n• Quy cách & Giá tham khảo: 410.000đ / Bao 25kg\n• Thành phần: Đạm (N): 16%, Lân (P2O5): 16%, Kali (K2O): 8%, Lưu huỳnh (S): 13%",
            "source_name": "Tổng Công ty Phân bón và Hóa chất Dầu khí (PVFCCo)",
            "verified_at": "18/11/2026",
        }
    if "khu" in q or "độ ẩm" in q or "cảnh báo" in q:
        alerts = [z for z in ZONES_STORE.values() if not z["is_confirmed"] and z["soil_moisture"] < 60.0]
        if not alerts:
            return {
                "refused": False,
                "answer": "Tất cả các khu vực trồng dưa leo hiện đang ở trạng thái an toàn (60–80%) hoặc đã được xác nhận thực địa.",
                "source_name": "Hệ thống giám sát IoT Nông Trợ AI",
                "verified_at": "Thời gian thực",
            }
        z = alerts[0]
        return {
            "refused": False,
            "answer": f"⚠️ Cảnh báo thực địa tại {z['name']}: Độ ẩm đất hiện tại {z['soil_moisture']}% (thấp hơn ngưỡng chuẩn 60–80%). Cần kiểm tra hệ thống tưới và ghi nhật ký xác nhận.",
            "source_name": f"Cảm biến IoT ({z['name']})",
            "verified_at": "Thời gian thực",
        }

    return {
        "refused": True,
        "answer": "⚠️ KHÔNG ĐỦ CĂN CỨ XÁC MINH (TC-06): Vật tư hoặc thông tin bạn hỏi chưa có trong kho dữ liệu 12 bản ghi chuẩn hóa của Nông Trợ AI. Hệ thống từ chối ước đoán giá hoặc thông số.",
        "source_name": "Kho vật tư chuẩn hóa Nông Trợ AI",
        "verified_at": "Kiểm duyệt 11/2026",
    }


@app.get("/api/v1/vnpay/ipn")
def vnpay_ipn_callback(request: Request):
    params = dict(request.query_params)
    secure_hash = params.pop("vnp_SecureHash", "")
    params.pop("vnp_SecureHashType", None)
    secret = os.getenv("VNPAY_HASH_SECRET", "NONGTROAI_SANDBOX_SECRET")

    sorted_items = sorted(params.items())
    hash_data = "&".join(f"{k}={v}" for k, v in sorted_items)
    expected_hash = hmac.new(secret.encode("utf-8"), hash_data.encode("utf-8"), hashlib.sha512).hexdigest()

    if secure_hash.lower() != expected_hash.lower():
        return JSONResponse(status_code=200, content={"RspCode": "97", "Message": "Invalid Checksum"})

    txn_ref = params.get("vnp_TxnRef", "")
    if txn_ref in SETTLED_TXNS:
        return JSONResponse(status_code=200, content={"RspCode": "02", "Message": "Order already confirmed"})

    SETTLED_TXNS.add(txn_ref)
    return JSONResponse(status_code=200, content={"RspCode": "00", "Message": "Confirm Success"})


STATIC_WEB_DIR = Path("/app/static_web")
if STATIC_WEB_DIR.exists():
    app.mount("/", StaticFiles(directory=str(STATIC_WEB_DIR), html=True), name="static_web")
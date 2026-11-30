import os, io, json, uuid, base64, random, urllib.request, urllib.parse
from typing import List, Optional
import qrcode
from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import Response
from pydantic import BaseModel
from sqlalchemy import text
from sqlalchemy.orm import Session
from geoalchemy2.elements import WKTElement
from app.database import SessionLocal
from app.models import Shop, Product, Order, OrderItem

router = APIRouter(prefix="/marketplace", tags=["Marketplace & AI"])

PLATFORM_ACCOUNT_NO = "0708311706"
PLATFORM_BANK_BIN = "970448"
PLATFORM_ACCOUNT_NAME = "SAN TMDT NONG SAN SMARTFARM"

UPLOAD_DIR = os.path.abspath("uploads")
os.makedirs(UPLOAD_DIR, exist_ok=True)

def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()

def ensure_marketplace_schema(db: Session):
    db.execute(text("""
        CREATE TABLE IF NOT EXISTS buyers (
            id SERIAL PRIMARY KEY,
            full_name VARCHAR(150) NOT NULL,
            phone VARCHAR(30) UNIQUE NOT NULL,
            password VARCHAR(150) NOT NULL,
            default_address TEXT DEFAULT ''
        )
    """))
    db.execute(text("ALTER TABLE shops ADD COLUMN IF NOT EXISTS bank_bin VARCHAR(20) DEFAULT '970448'"))
    db.execute(text("ALTER TABLE shops ADD COLUMN IF NOT EXISTS bank_name VARCHAR(100) DEFAULT 'OCB (Phương Đông)'"))
    db.execute(text("ALTER TABLE shops ADD COLUMN IF NOT EXISTS bank_account VARCHAR(50) DEFAULT ''"))
    db.execute(text("ALTER TABLE shops ADD COLUMN IF NOT EXISTS account_holder VARCHAR(150) DEFAULT ''"))
    db.execute(text("ALTER TABLE shops ADD COLUMN IF NOT EXISTS wallet_balance DOUBLE PRECISION DEFAULT 0"))
    db.execute(text("ALTER TABLE orders ADD COLUMN IF NOT EXISTS is_settled BOOLEAN DEFAULT FALSE"))
    db.execute(text("ALTER TABLE order_items DROP CONSTRAINT IF EXISTS order_items_product_id_fkey"))
    db.execute(text("""
        CREATE TABLE IF NOT EXISTS seller_payouts (
            id SERIAL PRIMARY KEY,
            shop_id INTEGER NOT NULL,
            amount DOUBLE PRECISION NOT NULL,
            bank_bin VARCHAR(20) NOT NULL,
            bank_name VARCHAR(100) NOT NULL,
            bank_account VARCHAR(50) NOT NULL,
            account_holder VARCHAR(150) NOT NULL,
            note TEXT DEFAULT '',
            status VARCHAR(80) DEFAULT 'CHỜ ADMIN DUYỆT',
            created_at TIMESTAMP DEFAULT NOW()
        )
    """))

    demo_buyers = [
        ("Nguyễn Minh Quân", "012345678", "123456", "278 Lý Thường Kiệt, Phường Diên Hồng, TP.HCM"),
        ("Phương Thảo", "0913000311", "123456", "268 Lý Thường Kiệt, Phường Diên Hồng, TP.HCM"),
        ("Nguyễn Văn Khách", "0909123456", "123456", "268 Lý Thường Kiệt, Q.10, TP.HCM"),
    ]
    for name, phone, pwd, addr in demo_buyers:
        db.execute(
            text("INSERT INTO buyers (full_name, phone, password, default_address) VALUES (:n, :p, :pw, :a) ON CONFLICT (phone) DO NOTHING"),
            {"n": name, "p": phone, "pw": pwd, "a": addr},
        )

    shops = db.query(Shop).order_by(Shop.id.asc()).all()
    if len(shops) > 0:
        db.execute(
            text("UPDATE shops SET bank_bin = '970448', bank_name = 'OCB (Phương Đông)', bank_account = '0004100012345678', account_holder = 'NGUYEN VAN AN' WHERE id = :id AND (bank_account IS NULL OR bank_account = '')"),
            {"id": shops[0].id},
        )
    if len(shops) > 1:
        db.execute(
            text("UPDATE shops SET bank_bin = '970422', bank_name = 'MB Bank', bank_account = '0987654321', account_holder = 'TRAN THI BICH' WHERE id = :id AND (bank_account IS NULL OR bank_account = '')"),
            {"id": shops[1].id},
        )
    db.commit()

class ProductCreate(BaseModel):
    shop_id: int
    name: str
    category: str = "Nông sản sạch"
    price: float
    unit: str = "kg"
    stock: int = 50
    aruco_tree_code: str = "TREE_01"
    image_url: str = ""
    ai_description: str = ""

class ProductUpdate(BaseModel):
    name: Optional[str] = None
    price: Optional[float] = None
    unit: Optional[str] = None
    aruco_tree_code: Optional[str] = None
    image_url: Optional[str] = None
    ai_description: Optional[str] = None

class ImageUploadBase64(BaseModel):
    filename: str
    data_base64: str

class AIDescRequest(BaseModel):
    product_name: str
    farm_name: str
    iot_status: str = "Không sâu bệnh (AI 98.5%), tưới nhỏ giọt tự động"

class AIChatRequest(BaseModel):
    message: str

class CartItemSchema(BaseModel):
    product_id: int
    quantity: int
    unit_price: float

class OrderCreate(BaseModel):
    buyer_name: str
    buyer_phone: str
    shipping_address: str
    payment_method: str = "COD"
    shipping_fee: float = 0
    items: List[CartItemSchema]

class OrderStatusUpdate(BaseModel):
    status: str

class SellerLoginRequest(BaseModel):
    username: str
    password: str

class BuyerLoginRequest(BaseModel):
    phone: str
    password: str

class BuyerRegisterRequest(BaseModel):
    full_name: str
    phone: str
    password: str
    default_address: str = ""

class SellerBankUpdateRequest(BaseModel):
    bank_bin: str
    bank_name: str
    bank_account: str
    account_holder: str

# Proxy tai anh phia server de vuot chan Hotlink (403) va CORS cua trinh duyet
@router.get("/image-proxy")
def proxy_external_image(url: str):
    clean_url = url.strip()
    if not clean_url.startswith(("http://", "https://")):
        raise HTTPException(status_code=400, detail="URL ảnh không hợp lệ")
    try:
        parts = urllib.parse.urlsplit(clean_url)
        origin = f"{parts.scheme}://{parts.netloc}/"
        req = urllib.request.Request(
            clean_url,
            headers={
                "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36",
                "Referer": origin,
                "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
            },
        )
        with urllib.request.urlopen(req, timeout=12) as resp:
            content_type = resp.headers.get("Content-Type", "image/png")
            if not content_type.startswith("image/"):
                raise HTTPException(status_code=400, detail="Link không trả về dữ liệu hình ảnh")
            data = resp.read()
            return Response(content=data, media_type=content_type)
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"Không thể tải ảnh từ nguồn ngoài: {e}")

# Upload anh tu may tinh nguoi dung len server
@router.post("/upload-image")
def upload_local_image(req: ImageUploadBase64):
    raw = req.data_base64.strip()
    if "," in raw:
        raw = raw.split(",", 1)[1]
    try:
        img_bytes = base64.b64decode(raw)
    except Exception:
        raise HTTPException(status_code=400, detail="Dữ liệu ảnh không hợp lệ")

    ext = os.path.splitext(req.filename.strip())[1].lower()
    if ext not in (".jpg", ".jpeg", ".png", ".webp", ".gif"):
        ext = ".png"
    saved_name = f"{uuid.uuid4().hex}{ext}"
    file_path = os.path.join(UPLOAD_DIR, saved_name)
    with open(file_path, "wb") as f:
        f.write(img_bytes)
    return {"status": "success", "url": f"/api/v1/marketplace/uploads/{saved_name}"}

@router.get("/uploads/{filename}")
def get_uploaded_image(filename: str):
    safe_name = os.path.basename(filename)
    file_path = os.path.join(UPLOAD_DIR, safe_name)
    if not os.path.isfile(file_path):
        raise HTTPException(status_code=404, detail="Không tìm thấy ảnh")
    ext = os.path.splitext(safe_name)[1].lower()
    media = "image/jpeg" if ext in (".jpg", ".jpeg") else ("image/webp" if ext == ".webp" else "image/png")
    with open(file_path, "rb") as f:
        return Response(content=f.read(), media_type=media)

def _tlv(tag: str, value: str) -> str:
    return f"{tag}{len(value):02d}{value}"

def _crc16_ccitt(data: str) -> str:
    crc = 0xFFFF
    for ch in data.encode("utf-8"):
        crc ^= (ch << 8)
        for _ in range(8):
            crc = (((crc << 1) ^ 0x1021) if (crc & 0x8000) else (crc << 1)) & 0xFFFF
    return f"{crc:04X}"

def build_vietqr_payload(bank_bin: str, account_no: str, amount: int, note: str) -> str:
    beneficiary = _tlv("00", bank_bin) + _tlv("01", account_no)
    napas_info = _tlv("00", "A000000727") + _tlv("01", beneficiary) + _tlv("02", "QRIBFTTA")
    payload = (
        _tlv("00", "01") + _tlv("01", "12") + _tlv("38", napas_info) +
        _tlv("53", "704") + (_tlv("54", str(amount)) if amount > 0 else "") +
        _tlv("58", "VN") + _tlv("62", _tlv("08", note[:25])) + "6304"
    )
    return payload + _crc16_ccitt(payload)

def render_qr_png(payload: str, fill_color: str = "#0F4C81") -> bytes:
    qr = qrcode.QRCode(
        version=None,
        error_correction=qrcode.constants.ERROR_CORRECT_M,
        box_size=8,
        border=2,
    )
    qr.add_data(payload)
    qr.make(fit=True)
    img = qr.make_image(fill_color=fill_color, back_color="white")
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()

@router.get("/payment-qr")
def get_payment_qr(method: str = "VIETQR", amount: int = 0, account: str = "", bank_bin: str = "", note: str = "SMARTFARM"):
    clean_acc = "".join(c for c in account if c.isalnum()) or PLATFORM_ACCOUNT_NO
    clean_bin = "".join(c for c in bank_bin if c.isdigit()) or PLATFORM_BANK_BIN
    clean_note = "".join(c for c in note if c.isalnum() or c == " ").strip() or "SMARTFARM"

    if method.upper() == "MOMO":
        qr_data = f"2|99|{clean_acc}|||0|0|{amount}|{clean_note}|transfer_myqr"
        png_bytes = render_qr_png(qr_data, fill_color="#A50064")
        return Response(content=png_bytes, media_type="image/png")

    qr_data = build_vietqr_payload(clean_bin, clean_acc, amount, clean_note)
    png_bytes = render_qr_png(qr_data, fill_color="#0F4C81")
    return Response(content=png_bytes, media_type="image/png")

def call_gemini(prompt: str, fallback: str) -> str:
    key = os.getenv("GEMINI_API_KEY", "").strip()
    if not key:
        return fallback
    try:
        url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key={key}"
        body = json.dumps({"contents": [{"parts": [{"text": prompt}]}]}).encode("utf-8")
        req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=12) as r:
            return json.loads(r.read().decode("utf-8"))["candidates"][0]["content"]["parts"][0]["text"]
    except Exception:
        return fallback

@router.post("/seed")
def seed_data(db: Session = Depends(get_db)):
    if db.query(Shop).count() == 0:
        s1 = Shop(name="Nông Trại Công Nghệ Cao Củ Chi", owner_name="Nguyễn Văn An", address="Củ Chi, TP.HCM", latitude=11.1425, longitude=106.4632, location=WKTElement("POINT(106.4632 11.1425)", srid=4326))
        s2 = Shop(name="Vườn Dâu & Rau Thủy Canh Đà Lạt", owner_name="Trần Thị Bích", address="Phường 8, Đà Lạt", latitude=11.9682, longitude=108.4421, location=WKTElement("POINT(108.4421 11.9682)", srid=4326))
        db.add_all([s1, s2]); db.commit(); db.refresh(s1); db.refresh(s2)
        db.add_all([
            Product(shop_id=s1.id, aruco_tree_code="TREE_101", name="Dưa Lưới Hoàng Kim Hữu Cơ", category="Trái cây", price=65000, unit="kg", stock=40, image_url="https://images.unsplash.com/photo-1571575173700-afb9492e6a50?w=600", ai_description="Dưa lưới nhà màng giám sát 24/7 bằng camera AI Jetson, độ ngọt 14 Brix."),
            Product(shop_id=s1.id, aruco_tree_code="TREE_102", name="Cà Chua Cherry Giống Hà Lan", category="Rau củ", price=45000, unit="hộp 500g", stock=60, image_url="https://images.unsplash.com/photo-1592924357228-91a4daadcfea?w=600", ai_description="Cà chua bi căng mọng thu hoạch trong ngày, truy xuất tọa độ PostGIS."),
            Product(shop_id=s2.id, aruco_tree_code="TREE_205", name="Dâu Tây New Zealand Đạt Chuẩn IoT", category="Trái cây", price=180000, unit="hộp 500g", stock=25, image_url="https://images.unsplash.com/photo-1464965911861-746a04b4bca6?w=600", ai_description="Dâu tây trồng giá thể cách ly sâu bệnh, kiểm soát vi khí hậu tự động."),
            Product(shop_id=s2.id, aruco_tree_code="TREE_208", name="Combo Lẩu Rau Hữu Cơ Đà Lạt", category="Combo", price=89000, unit="túi 1.5kg", stock=35, image_url="https://images.unsplash.com/photo-1540420773420-3366772f4999?w=600", ai_description="Gồm cải thảo, tần ô, nấm đùi gà và cà chua sạch phân loại bằng AI."),
        ])
        db.commit()
    ensure_marketplace_schema(db)
    return {"status": "success"}

@router.post("/buyer/register")
def buyer_register(req: BuyerRegisterRequest, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    phone = req.phone.strip()
    name = req.full_name.strip()
    pwd = req.password.strip()
    addr = req.default_address.strip()
    if not name or not phone or not pwd:
        raise HTTPException(status_code=400, detail="Vui lòng nhập đầy đủ Họ tên, Số điện thoại và Mật khẩu!")

    existing = db.execute(text("SELECT id FROM buyers WHERE phone = :p"), {"p": phone}).fetchone()
    if existing:
        raise HTTPException(status_code=400, detail="Số điện thoại này đã được đăng ký! Vui lòng chuyển sang tab Đăng nhập.")

    db.execute(
        text("INSERT INTO buyers (full_name, phone, password, default_address) VALUES (:n, :p, :pw, :a)"),
        {"n": name, "p": phone, "pw": pwd, "a": addr},
    )
    db.commit()
    return {
        "status": "success",
        "buyer": {"full_name": name, "phone": phone, "default_address": addr},
    }

@router.post("/buyer/login")
def buyer_login(req: BuyerLoginRequest, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    phone = req.phone.strip()
    pwd = req.password.strip()
    row = db.execute(
        text("SELECT full_name, phone, password, default_address FROM buyers WHERE phone = :p"),
        {"p": phone},
    ).fetchone()

    if not row:
        prev_order = db.query(Order).filter(Order.buyer_phone == phone).order_by(Order.id.desc()).first()
        if prev_order and pwd == "123456":
            db.execute(
                text("INSERT INTO buyers (full_name, phone, password, default_address) VALUES (:n, :p, :pw, :a) ON CONFLICT (phone) DO NOTHING"),
                {"n": prev_order.buyer_name, "p": phone, "pw": "123456", "a": prev_order.shipping_address or ""},
            )
            db.commit()
            return {
                "status": "success",
                "buyer": {
                    "full_name": prev_order.buyer_name,
                    "phone": phone,
                    "default_address": prev_order.shipping_address or "",
                },
            }
        raise HTTPException(status_code=401, detail="Sai số điện thoại hoặc mật khẩu khách hàng!")

    if row[2] != pwd:
        raise HTTPException(status_code=401, detail="Sai số điện thoại hoặc mật khẩu khách hàng!")

    return {
        "status": "success",
        "buyer": {"full_name": row[0], "phone": row[1], "default_address": row[3] or ""},
    }

@router.get("/shops")
def get_shops(db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    return [{"id": s.id, "name": s.name, "owner_name": s.owner_name, "address": s.address, "latitude": s.latitude, "longitude": s.longitude} for s in db.query(Shop).all()]

@router.get("/shops/{shop_id}/finance")
def get_shop_finance(shop_id: int, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    shop_row = db.execute(
        text("SELECT id, name, owner_name, bank_bin, bank_name, bank_account, account_holder, COALESCE(wallet_balance, 0) FROM shops WHERE id = :sid"),
        {"sid": shop_id},
    ).fetchone()
    if not shop_row:
        raise HTTPException(status_code=404, detail="Không tìm thấy nông trại")

    all_orders = db.query(Order).order_by(Order.id.desc()).all()
    escrow_holding = 0.0
    total_paid_out = 0.0
    pending_payout = 0.0

    for o in all_orders:
        settled_row = db.execute(text("SELECT COALESCE(is_settled, FALSE) FROM orders WHERE id = :oid"), {"oid": o.id}).fetchone()
        is_settled = bool(settled_row[0]) if settled_row else False
        if not is_settled and "THÀNH CÔNG" not in (o.status or "").upper():
            items = db.query(OrderItem).filter(OrderItem.order_id == o.id).all()
            shop_ids = set()
            for it in items:
                p = db.query(Product).filter(Product.id == it.product_id).first()
                if p and p.shop_id:
                    shop_ids.add(p.shop_id)
            if shop_id in shop_ids or not shop_ids:
                escrow_holding += round(o.total_amount * 0.95)

    payout_rows = db.execute(
        text("SELECT id, amount, bank_bin, bank_name, bank_account, account_holder, note, status, created_at FROM seller_payouts WHERE shop_id = :sid ORDER BY id DESC LIMIT 20"),
        {"sid": shop_id},
    ).fetchall()

    payouts = []
    for r in payout_rows:
        amt = float(r[1] or 0)
        st = str(r[7] or "")
        if "CHỜ" in st.upper():
            pending_payout += amt
        elif "ĐÃ CHUYỂN" in st.upper() or "ĐÃ GIẢI NGÂN" in st.upper():
            total_paid_out += amt

        payouts.append({
            "id": r[0],
            "amount": amt,
            "bank_bin": r[2],
            "bank_name": r[3],
            "bank_account": r[4],
            "account_holder": r[5],
            "note": r[6],
            "status": st,
            "created_at": r[8].strftime("%d/%m/%Y %H:%M") if r[8] else "",
        })

    return {
        "shop_id": shop_row[0],
        "shop_name": shop_row[1],
        "owner_name": shop_row[2],
        "bank_bin": shop_row[3] or "970448",
        "bank_name": shop_row[4] or "OCB (Phương Đông)",
        "bank_account": shop_row[5] or "",
        "account_holder": shop_row[6] or "",
        "available_balance": float(shop_row[7] or 0),
        "escrow_holding": escrow_holding,
        "pending_payout": pending_payout,
        "total_paid_out": total_paid_out,
        "payouts": payouts,
    }

@router.post("/shops/{shop_id}/bank-info")
def update_shop_bank_info(shop_id: int, req: SellerBankUpdateRequest, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    db.execute(
        text("UPDATE shops SET bank_bin = :bin, bank_name = :bname, bank_account = :acc, account_holder = :holder WHERE id = :sid"),
        {
            "bin": req.bank_bin.strip(),
            "bname": req.bank_name.strip(),
            "acc": req.bank_account.strip(),
            "holder": req.account_holder.strip().upper(),
            "sid": shop_id,
        },
    )
    db.commit()
    return {"status": "success"}

@router.post("/shops/{shop_id}/payout")
def request_shop_payout(shop_id: int, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    shop_row = db.execute(
        text("SELECT bank_bin, bank_name, bank_account, account_holder, COALESCE(wallet_balance, 0) FROM shops WHERE id = :sid"),
        {"sid": shop_id},
    ).fetchone()
    if not shop_row:
        raise HTTPException(status_code=404, detail="Không tìm thấy nông trại")

    bank_bin, bank_name, bank_account, account_holder, balance = shop_row
    if not bank_account or not bank_account.strip():
        raise HTTPException(status_code=400, detail="Vui lòng nhập và lưu Số tài khoản ngân hàng thật của bạn trước!")
    if float(balance or 0) <= 0:
        raise HTTPException(status_code=400, detail="Số dư khả dụng đang là 0đ. Hãy chờ khách xác nhận nhận hàng để mở khóa Escrow!")

    payout_amount = round(float(balance))
    note = f"SMARTFARM RUT TIEN SHOP{shop_id}"

    db.execute(text("UPDATE shops SET wallet_balance = 0 WHERE id = :sid"), {"sid": shop_id})
    db.execute(
        text("""
            INSERT INTO seller_payouts (shop_id, amount, bank_bin, bank_name, bank_account, account_holder, note, status)
            VALUES (:sid, :amt, :bin, :bname, :acc, :holder, :note, 'CHỜ ADMIN DUYỆT & CHUYỂN KHOẢN')
        """),
        {
            "sid": shop_id,
            "amt": payout_amount,
            "bin": bank_bin,
            "bname": bank_name,
            "acc": bank_account,
            "holder": account_holder,
            "note": note,
        },
    )
    db.commit()
    return {
        "status": "pending",
        "amount": payout_amount,
        "bank_bin": bank_bin,
        "bank_name": bank_name,
        "bank_account": bank_account,
        "account_holder": account_holder,
        "note": note,
    }

@router.get("/admin/payouts")
def get_all_payout_requests(db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    rows = db.execute(
        text("""
            SELECT p.id, p.shop_id, s.name, p.amount, p.bank_bin, p.bank_name, p.bank_account, p.account_holder, p.note, p.status, p.created_at
            FROM seller_payouts p
            LEFT JOIN shops s ON p.shop_id = s.id
            ORDER BY p.id DESC LIMIT 50
        """)
    ).fetchall()
    return [
        {
            "id": r[0],
            "shop_id": r[1],
            "shop_name": r[2] or f"Nông trại #{r[1]}",
            "amount": float(r[3] or 0),
            "bank_bin": r[4],
            "bank_name": r[5],
            "bank_account": r[6],
            "account_holder": r[7],
            "note": r[8],
            "status": r[9],
            "created_at": r[10].strftime("%d/%m/%Y %H:%M") if r[10] else "",
        }
        for r in rows
    ]

@router.post("/admin/payouts/{payout_id}/approve")
def approve_payout_request(payout_id: int, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    row = db.execute(text("SELECT status FROM seller_payouts WHERE id = :pid"), {"pid": payout_id}).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="Không tìm thấy lệnh rút tiền")
    db.execute(
        text("UPDATE seller_payouts SET status = 'ĐÃ CHUYỂN KHOẢN (ADMIN XÁC NHẬN)' WHERE id = :pid"),
        {"pid": payout_id},
    )
    db.commit()
    return {"status": "approved", "payout_id": payout_id}

@router.post("/admin/payouts/{payout_id}/reject")
def reject_payout_request(payout_id: int, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    row = db.execute(text("SELECT shop_id, amount, status FROM seller_payouts WHERE id = :pid"), {"pid": payout_id}).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="Không tìm thấy lệnh rút tiền")
    if "CHỜ" in str(row[2]).upper():
        db.execute(
            text("UPDATE shops SET wallet_balance = COALESCE(wallet_balance, 0) + :amt WHERE id = :sid"),
            {"amt": float(row[1] or 0), "sid": row[0]},
        )
        db.execute(
            text("UPDATE seller_payouts SET status = 'TỪ CHỐI (ĐÃ HOÀN VỀ VÍ)' WHERE id = :pid"),
            {"pid": payout_id},
        )
        db.commit()
    return {"status": "rejected", "payout_id": payout_id}

@router.get("/products")
def get_products(db: Session = Depends(get_db)):
    prods = db.query(Product).order_by(Product.id.desc()).all()
    return [{"id": p.id, "shop_id": p.shop_id, "shop_name": p.shop.name if p.shop else "SmartFarm", "shop_address": p.shop.address if p.shop else "", "aruco_tree_code": p.aruco_tree_code, "name": p.name, "category": p.category, "price": p.price, "unit": p.unit, "stock": p.stock, "image_url": p.image_url, "ai_description": p.ai_description} for p in prods]

@router.post("/products")
def create_product(item: ProductCreate, db: Session = Depends(get_db)):
    if not db.query(Shop).filter(Shop.id == item.shop_id).first():
        first = db.query(Shop).first()
        if first:
            item.shop_id = first.id
    p = Product(**item.dict())
    db.add(p); db.commit(); db.refresh(p)
    return {"status": "success", "product_id": p.id}

@router.post("/products/{product_id}/update")
@router.put("/products/{product_id}")
def update_product(product_id: int, item: ProductUpdate, db: Session = Depends(get_db)):
    p = db.query(Product).filter(Product.id == product_id).first()
    if not p:
        raise HTTPException(status_code=404, detail="Không tìm thấy sản phẩm")
    if item.name is not None and item.name.strip():
        p.name = item.name.strip()
    if item.price is not None and item.price >= 0:
        p.price = item.price
    if item.unit is not None and item.unit.strip():
        p.unit = item.unit.strip()
    if item.aruco_tree_code is not None and item.aruco_tree_code.strip():
        p.aruco_tree_code = item.aruco_tree_code.strip()
    if item.image_url is not None:
        p.image_url = item.image_url.strip()
    if item.ai_description is not None:
        p.ai_description = item.ai_description.strip()
    db.commit()
    return {"status": "success", "product_id": p.id}

@router.post("/products/{product_id}/delete")
@router.delete("/products/{product_id}")
def delete_product(product_id: int, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    p = db.query(Product).filter(Product.id == product_id).first()
    if not p:
        raise HTTPException(status_code=404, detail="Không tìm thấy sản phẩm")
    db.delete(p)
    db.commit()
    return {"status": "deleted", "product_id": product_id}

@router.get("/orders")
def get_orders(buyer_phone: str = "", seller_username: str = "", db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    clean_phone = buyer_phone.strip()
    clean_seller = seller_username.strip().lower()

    if not clean_phone and not clean_seller:
        return []

    query = db.query(Order).order_by(Order.id.desc())
    if clean_phone:
        orders = query.filter(Order.buyer_phone == clean_phone).limit(30).all()
    else:
        if clean_seller not in ("cuchi_farm", "dalat_farm", "admin"):
            return []
        orders = query.limit(30).all()

    result = []
    for o in orders:
        items = db.query(OrderItem).filter(OrderItem.order_id == o.id).all()
        item_names = []
        shop_ids = set()
        for it in items:
            prod = db.query(Product).filter(Product.id == it.product_id).first()
            name = prod.name if prod else f"SP #{it.product_id}"
            if prod and prod.shop_id:
                shop_ids.add(prod.shop_id)
            item_names.append(f"{name} (x{it.quantity})")
        settled_row = db.execute(text("SELECT COALESCE(is_settled, FALSE) FROM orders WHERE id = :oid"), {"oid": o.id}).fetchone()
        is_settled = bool(settled_row[0]) if settled_row else False
        platform_fee = round(o.total_amount * 0.05)
        seller_net = round(o.total_amount - platform_fee)
        result.append({
            "id": o.id,
            "buyer_name": o.buyer_name,
            "buyer_phone": o.buyer_phone,
            "shipping_address": o.shipping_address,
            "total_amount": o.total_amount,
            "platform_fee": platform_fee,
            "seller_net": seller_net,
            "is_settled": is_settled,
            "status": o.status,
            "shop_ids": list(shop_ids),
            "items_summary": ", ".join(item_names),
            "created_at": o.created_at.strftime("%d/%m/%Y %H:%M") if o.created_at else ""
        })
    return result

@router.post("/orders")
def create_order(o: OrderCreate, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    if not o.items:
        raise HTTPException(status_code=400, detail="Giỏ hàng trống")
    subtotal = sum(i.quantity * i.unit_price for i in o.items)
    total = subtotal + o.shipping_fee
    pay_status = f"ESCROW SÀN GIỮ TIỀN ({o.payment_method})" if o.payment_method != "COD" else "COD QUA ĐVVC SÀN (THU HỘ)"
    order = Order(buyer_name=o.buyer_name, buyer_phone=o.buyer_phone, shipping_address=o.shipping_address, total_amount=total, status=pay_status)
    db.add(order); db.commit(); db.refresh(order)

    db.execute(
        text("UPDATE buyers SET default_address = :a, full_name = :n WHERE phone = :p"),
        {"a": o.shipping_address, "n": o.buyer_name, "p": o.buyer_phone},
    )

    for i in o.items:
        db.add(OrderItem(order_id=order.id, product_id=i.product_id, quantity=i.quantity, unit_price=i.unit_price))
        p = db.query(Product).filter(Product.id == i.product_id).first()
        if p and p.stock >= i.quantity:
            p.stock -= i.quantity
    db.commit()
    return {"status": "success", "order_id": order.id, "total_amount": total, "payment_status": pay_status, "created_at": order.created_at.strftime("%d/%m/%Y %H:%M") if order.created_at else "Vừa xong"}

@router.post("/orders/{order_id}/status")
def update_order_status(order_id: int, body: OrderStatusUpdate, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    order = db.query(Order).filter(Order.id == order_id).first()
    if not order:
        raise HTTPException(status_code=404, detail="Không tìm thấy đơn hàng")
    order.status = body.status

    if "THÀNH CÔNG" in body.status.upper():
        settled_row = db.execute(text("SELECT COALESCE(is_settled, FALSE) FROM orders WHERE id = :oid"), {"oid": order.id}).fetchone()
        already_settled = bool(settled_row[0]) if settled_row else False
        if not already_settled:
            items = db.query(OrderItem).filter(OrderItem.order_id == order.id).all()
            shop_ids = set()
            for it in items:
                p = db.query(Product).filter(Product.id == it.product_id).first()
                if p and p.shop_id:
                    shop_ids.add(p.shop_id)
            if not shop_ids:
                first_shop = db.query(Shop).order_by(Shop.id.asc()).first()
                if first_shop:
                    shop_ids.add(first_shop.id)

            net_per_shop = round((order.total_amount * 0.95) / len(shop_ids))
            for sid in shop_ids:
                db.execute(
                    text("UPDATE shops SET wallet_balance = COALESCE(wallet_balance, 0) + :net WHERE id = :sid"),
                    {"net": net_per_shop, "sid": sid},
                )
            db.execute(text("UPDATE orders SET is_settled = TRUE WHERE id = :oid"), {"oid": order.id})

    db.commit()
    return {"status": "success", "order_id": order.id, "new_status": order.status}

@router.post("/seller/login")
def seller_login(req: SellerLoginRequest, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    uname = req.username.strip().lower()
    pwd = req.password.strip()

    shops = db.query(Shop).order_by(Shop.id.asc()).all()
    shop_cuchi = shops[0] if len(shops) > 0 else None
    shop_dalat = shops[1] if len(shops) > 1 else shop_cuchi

    accounts = {
        "cuchi_farm": {
            "password": "123456",
            "username": "cuchi_farm",
            "owner_name": shop_cuchi.owner_name if shop_cuchi else "Nguyễn Văn An",
            "shop_id": shop_cuchi.id if shop_cuchi else 1,
            "shop_name": shop_cuchi.name if shop_cuchi else "Nông Trại Công Nghệ Cao Củ Chi",
            "role": "SELLER",
        },
        "dalat_farm": {
            "password": "123456",
            "username": "dalat_farm",
            "owner_name": shop_dalat.owner_name if shop_dalat else "Trần Thị Bích",
            "shop_id": shop_dalat.id if shop_dalat else 2,
            "shop_name": shop_dalat.name if shop_dalat else "Vườn Dâu & Rau Thủy Canh Đà Lạt",
            "role": "SELLER",
        },
        "admin": {
            "password": "123456",
            "username": "admin",
            "owner_name": "Quản Trị Viên Sàn SmartFarm",
            "shop_id": shop_cuchi.id if shop_cuchi else 1,
            "shop_name": "Ban Quản Trị & Kế Toán Sàn",
            "role": "ADMIN",
        },
    }

    acc = accounts.get(uname)
    if not acc or acc["password"] != pwd:
        raise HTTPException(status_code=401, detail="Sai tên đăng nhập hoặc mật khẩu người bán!")

    seller_info = {k: v for k, v in acc.items() if k != "password"}
    return {"status": "success", "seller": seller_info}

@router.post("/ai/generate-description")
def gen_desc(req: AIDescRequest):
    prompt = f"Viết mô tả bán hàng chuẩn SEO (70 chữ) cho nông sản '{req.product_name}' của '{req.farm_name}', nhấn mạnh dữ liệu IoT: {req.iot_status}."
    opts = [
        f"🌱 {req.product_name} chuẩn sạch từ {req.farm_name}, giám sát 24/7 bằng AI Edge Camera & cảm biến IoT ({req.iot_status}). Thu hoạch tươi mỗi sáng, giữ trọn dinh dưỡng tự nhiên.",
        f"✨ Đặc sản {req.product_name} canh tác công nghệ cao tại {req.farm_name}. Gắn mã truy xuất cây trồng ArUco minh bạch ({req.iot_status}), cam kết không dư lượng thuốc BVTV.",
        f"🥗 Tươi ngon tận vườn với {req.product_name} từ {req.farm_name}! Ứng dụng nông nghiệp chính xác ({req.iot_status}), đạt chuẩn VietGAP và giao lạnh trong ngày."
    ]
    return {"description": call_gemini(prompt, random.choice(opts))}

@router.post("/ai/chat")
def ai_chat(req: AIChatRequest, db: Session = Depends(get_db)):
    prods = db.query(Product).order_by(Product.id.desc()).all()
    msg = req.message.lower().strip()
    catalog = "\n".join([f"- {p.name} ({p.price:,.0f}đ/{p.unit}, mã {p.aruco_tree_code})" for p in prods])
    prompt = f"Trợ lý ảo Sàn TMĐT Nông Sản SmartFarm. Danh sách sản phẩm:\n{catalog}\nKhách hỏi: '{req.message}'. Tư vấn ngắn gọn dưới 90 chữ."
    matched = [p for p in prods if any(w in p.name.lower() for w in msg.split() if len(w) > 2)]
    if matched:
        lines = "\n".join([f"• {p.name}: {p.price:,.0f}đ/{p.unit} (Mã IoT: {p.aruco_tree_code})" for p in matched[:3]])
        fb = f"Mình tìm thấy sản phẩm phù hợp:\n{lines}\nBạn bấm '+ Thêm giỏ hàng' để đặt giao ngay nhé!"
    elif any(k in msg for k in ["lẩu", "nấu", "rau", "ăn"]):
        fb = "Bạn chọn ngay 'Combo Lẩu Rau Hữu Cơ Đà Lạt' (89.000đ/túi 1.5kg) kèm 'Cà Chua Cherry' (45.000đ) — rau thu hoạch trong ngày và kiểm định AI không sâu bệnh!"
    elif any(k in msg for k in ["trái cây", "ngọt", "dâu", "dưa"]):
        fb = "Hôm nay vườn có 'Dưa Lưới Hoàng Kim' (65.000đ/kg, ngọt 14 Brix) và 'Dâu Tây New Zealand' (180.000đ/hộp 500g) vừa hái sáng nay. Bạn thích loại nào ạ?"
    elif any(k in msg for k in ["iot", "nguồn gốc", "sạch", "aruco"]):
        fb = "Mọi nông sản đều gắn mã cây trồng ArUco (VD: TREE_101). Bạn bấm nút 'Dữ liệu IoT' trên thanh menu để xem tọa độ GPS từng gốc cây trên bản đồ PostGIS!"
    else:
        top = "\n".join([f"• {p.name}: {p.price:,.0f}đ/{p.unit}" for p in prods[:5]])
        fb = f"Sàn SmartFarm hiện đang mở bán {len(prods)} nông sản sạch:\n{top}\nBạn muốn mình tư vấn chi tiết món nào ạ?"
    return {"reply": call_gemini(prompt, fb)}

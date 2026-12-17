import os, io, json, uuid, base64, random, urllib.request, urllib.parse
from typing import List, Optional
import qrcode
from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import Response
from pydantic import BaseModel
from sqlalchemy import text
from sqlalchemy.orm import Session
from app.database import SessionLocal
from app.models import Shop, Product, Order, OrderItem

router = APIRouter(prefix="/marketplace", tags=["Marketplace & Payment"])

PLATFORM_ACCOUNT_NO = "0708311706"
PLATFORM_BANK_BIN = "970448"
PLATFORM_ACCOUNT_NAME = "NONG TRO AI VIET NAM"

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
    db.commit()


class ProductCreate(BaseModel):
    shop_id: int
    name: str
    category: str = "Nông sản VietGAP"
    price: float
    unit: str = "kg"
    stock: int = 50
    image_url: str = ""
    ai_description: str = ""


class ProductUpdate(BaseModel):
    name: Optional[str] = None
    price: Optional[float] = None
    unit: Optional[str] = None
    image_url: Optional[str] = None
    ai_description: Optional[str] = None


class CartItemSchema(BaseModel):
    product_id: int
    quantity: int
    unit_price: float


class OrderCreate(BaseModel):
    buyer_name: str
    buyer_phone: str
    shipping_address: str
    payment_method: str = "VNPAY"
    shipping_fee: float = 0
    items: List[CartItemSchema]


class OrderStatusUpdate(BaseModel):
    status: str


@router.get("/shops")
def get_shops(db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    return [
        {
            "id": s.id,
            "name": s.name,
            "owner_name": s.owner_name,
            "address": s.address,
        }
        for s in db.query(Shop).all()
    ]


@router.get("/products")
def get_products(db: Session = Depends(get_db)):
    prods = db.query(Product).order_by(Product.id.desc()).all()
    return [
        {
            "id": p.id,
            "shop_id": p.shop_id,
            "shop_name": p.shop.name if p.shop else "Nông Trợ AI",
            "shop_address": p.shop.address if p.shop else "",
            "name": p.name,
            "category": p.category,
            "price": p.price,
            "unit": p.unit,
            "stock": p.stock,
            "image_url": p.image_url,
            "ai_description": p.ai_description,
        }
        for p in prods
    ]


@router.post("/products")
def create_product(item: ProductCreate, db: Session = Depends(get_db)):
    if not db.query(Shop).filter(Shop.id == item.shop_id).first():
        first = db.query(Shop).first()
        if first:
            item.shop_id = first.id
    p = Product(**item.dict())
    db.add(p)
    db.commit()
    db.refresh(p)
    return {"status": "success", "product_id": p.id}


@router.post("/orders/{order_id}/status")
def update_order_status(order_id: int, body: OrderStatusUpdate, db: Session = Depends(get_db)):
    ensure_marketplace_schema(db)
    order = db.query(Order).filter(Order.id == order_id).first()
    if not order:
        raise HTTPException(status_code=404, detail="Không tìm thấy đơn hàng")
    order.status = body.status

    if "PAID" in body.status.upper() or "THÀNH CÔNG" in body.status.upper():
        settled_row = db.execute(
            text("SELECT COALESCE(is_settled, FALSE) FROM orders WHERE id = :oid"),
            {"oid": order.id},
        ).fetchone()
        already_settled = bool(settled_row[0]) if settled_row else False
        if not already_settled:
            db.execute(text("UPDATE orders SET is_settled = TRUE WHERE id = :oid"), {"oid": order.id})

    db.commit()
    return {"status": "success", "order_id": order.id, "new_status": order.status}
from sqlalchemy import Column, Integer, Float, String, DateTime, ForeignKey, Text, Boolean
from sqlalchemy.orm import relationship
from sqlalchemy.sql import func
from app.database import Base


class UserAccount(Base):
    __tablename__ = "user_accounts"

    id = Column(Integer, primary_key=True, index=True)
    username = Column(String(80), unique=True, nullable=False, index=True)
    full_name = Column(String(150), nullable=False)
    phone = Column(String(20), nullable=True)
    password_hash = Column(String(255), nullable=False)
    role = Column(String(30), nullable=False, default="farmer")  # farmer | caretaker | coopManager
    plan_type = Column(String(30), nullable=False, default="TRIAL_14D")
    plan_end_at = Column(DateTime, nullable=True)
    is_active = Column(Boolean, nullable=False, default=True)
    demo_mode = Column(Boolean, nullable=False, default=False)
    created_at = Column(DateTime, server_default=func.now())


class AuthSession(Base):
    __tablename__ = "auth_sessions"

    token_hash = Column(String(64), primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("user_accounts.id"), nullable=False, index=True)
    expires_at = Column(DateTime, nullable=False)
    created_at = Column(DateTime, server_default=func.now())


class SubscriptionTransaction(Base):
    __tablename__ = "subscription_transactions"

    id = Column(Integer, primary_key=True, index=True)
    txn_ref = Column(String(64), unique=True, nullable=False, index=True)
    user_id = Column(Integer, ForeignKey("user_accounts.id"), nullable=False, index=True)
    plan_code = Column(String(30), nullable=False)
    plan_name = Column(String(120), nullable=False)
    amount_vnd = Column(Integer, nullable=False)
    status = Column(String(20), nullable=False, default="PENDING")  # PENDING | PAID | CANCELLED | FAILED
    is_settled = Column(Boolean, nullable=False, default=False)
    vnp_response_code = Column(String(10), nullable=True)
    vnp_transaction_no = Column(String(64), nullable=True)
    vnp_bank_code = Column(String(30), nullable=True)
    paid_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, server_default=func.now())


class FarmZone(Base):
    __tablename__ = "farm_zones"

    id = Column(Integer, primary_key=True, index=True)
    owner_id = Column(Integer, nullable=False, index=True)
    name = Column(String(150), nullable=False)
    crop_type = Column(String(120), default="Canh tác tổng hợp VietGAP")
    node_id = Column(String(50), nullable=False)
    moisture_min = Column(Float, default=60.0)
    moisture_max = Column(Float, default=80.0)
    soil_moisture = Column(Float, nullable=True, default=0.0)
    temperature = Column(Float, nullable=True, default=0.0)
    recorded_at = Column(DateTime, nullable=True)
    is_confirmed = Column(Boolean, default=False)
    assigned_caretaker_ids = Column(Text, default="[]")

    # Phân biệt minh bạch nguồn số liệu & ghép nối thiết bị thật
    source_type = Column(String(20), nullable=False, default="none")  # none | iot_device | simulator | manual_input
    battery_pct = Column(Integer, nullable=True)
    device_token_hash = Column(String(64), nullable=True)
    device_token_prefix = Column(String(16), nullable=True)
    device_paired_at = Column(DateTime, nullable=True)
    last_seen_at = Column(DateTime, nullable=True)
    is_demo_zone = Column(Boolean, nullable=False, default=False)


class TelemetryRecord(Base):
    __tablename__ = "telemetry_records"

    id = Column(Integer, primary_key=True, index=True)
    zone_id = Column(Integer, ForeignKey("farm_zones.id"), nullable=False, index=True)
    node_id = Column(String(50), nullable=False)
    soil_moisture = Column(Float, nullable=False)
    temperature = Column(Float, nullable=False)
    source_type = Column(String(20), nullable=False, default="simulator")  # iot_device | simulator | manual_input
    battery_pct = Column(Integer, nullable=True)
    note = Column(Text, nullable=True)
    recorded_at = Column(DateTime, server_default=func.now())


class FieldLog(Base):
    __tablename__ = "field_logs"

    id = Column(String(64), primary_key=True, index=True)
    zone_id = Column(Integer, ForeignKey("farm_zones.id"), nullable=False, index=True)
    zone_name = Column(String(150), nullable=False)
    author_id = Column(Integer, nullable=False)
    author_name = Column(String(120), nullable=False)
    note = Column(Text, nullable=False)
    image_urls = Column(Text, default="[]")
    is_confirmed = Column(Boolean, default=True)
    created_at = Column(DateTime, server_default=func.now())


class MaterialItemModel(Base):
    __tablename__ = "materials"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(200), nullable=False)
    category = Column(String(80), default="Phân bón")
    spec_unit = Column(String(50), nullable=False)
    ref_price = Column(Float, nullable=True)
    composition = Column(Text, nullable=False)
    usage_guide = Column(Text, nullable=False)
    source_name = Column(String(255), nullable=False)
    source_url = Column(Text, default="")
    verified_at = Column(String(30), nullable=False)
    is_approved = Column(Boolean, default=True)


class Shop(Base):
    __tablename__ = "shops"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(150), nullable=False)
    owner_name = Column(String(100))
    address = Column(String(255))
    products = relationship("Product", back_populates="shop")


class Product(Base):
    __tablename__ = "products"

    id = Column(Integer, primary_key=True, index=True)
    shop_id = Column(Integer, ForeignKey("shops.id"))
    name = Column(String(200), nullable=False)
    category = Column(String(100), default="Nông sản VietGAP")
    price = Column(Float, nullable=False)
    unit = Column(String(30), default="kg")
    stock = Column(Integer, default=50)
    image_url = Column(Text)
    ai_description = Column(Text)
    shop = relationship("Shop", back_populates="products")


class Order(Base):
    __tablename__ = "orders"

    id = Column(Integer, primary_key=True, index=True)
    buyer_name = Column(String(100), nullable=False)
    buyer_phone = Column(String(20), nullable=False)
    shipping_address = Column(Text, nullable=False)
    total_amount = Column(Float, nullable=False)
    status = Column(String(50), default="CONFIRMED")
    created_at = Column(DateTime, server_default=func.now())


class OrderItem(Base):
    __tablename__ = "order_items"

    id = Column(Integer, primary_key=True, index=True)
    order_id = Column(Integer, ForeignKey("orders.id"))
    product_id = Column(Integer, ForeignKey("products.id"))
    quantity = Column(Integer, nullable=False)
    unit_price = Column(Float, nullable=False)
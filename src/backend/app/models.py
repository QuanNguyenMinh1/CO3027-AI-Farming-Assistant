from sqlalchemy import Column, Integer, Float, String, DateTime, ForeignKey, Text
from sqlalchemy.orm import relationship
from sqlalchemy.sql import func
from geoalchemy2 import Geometry

from app.database import Base


class TreeTelemetry(Base):
    __tablename__ = "tree_telemetry"

    id = Column(Integer, primary_key=True)
    aruco_id = Column(String)
    latitude = Column(Float)
    longitude = Column(Float)
    disease = Column(String)
    confidence = Column(Float)
    image_url = Column(String)
    created_at = Column(DateTime, server_default=func.now())
    location = Column(Geometry("POINT", srid=4326))


class Shop(Base):
    __tablename__ = "shops"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(150), nullable=False)
    owner_name = Column(String(100))
    address = Column(String(255))
    latitude = Column(Float, nullable=False)
    longitude = Column(Float, nullable=False)
    location = Column(Geometry("POINT", srid=4326))
    products = relationship("Product", back_populates="shop")


class Product(Base):
    __tablename__ = "products"

    id = Column(Integer, primary_key=True, index=True)
    shop_id = Column(Integer, ForeignKey("shops.id"))
    aruco_tree_code = Column(String(50), nullable=True)
    name = Column(String(200), nullable=False)
    category = Column(String(100), default="Rau củ hữu cơ")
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
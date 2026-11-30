import io
from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import StreamingResponse
from minio import Minio
from minio.error import S3Error
from sqlalchemy import text
from sqlalchemy.orm import Session

from app.database import SessionLocal
from app.models import TreeTelemetry
from app.schemas import TelemetryCreate
from app.security import verify_api_key

import os

from fastapi import APIRouter
from minio import Minio

# Router KHÔNG để prefix ở đây
router = APIRouter()

# # Khởi tạo MinIO Client
minio_client = Minio(
    os.getenv("MINIO_ENDPOINT", "minio:9000"),
    access_key=os.getenv("MINIO_ACCESS_KEY", "admin"),
    secret_key=os.getenv("MINIO_SECRET_KEY", "password123"),
    secure=False
)
# minio_client = Minio(
#     "minio:9000",
#     # access_key="minioadmin",
#     access_key="admin",
#     # secret_key="minioadmin",
#     secret_key="password123",
#     secure=False
# )

def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()

# 1. POST TELEMETRY
# @router.post("/telemetry")
@router.post(
    "/telemetry",
    tags=["Telemetry"]
)
def receive_data(
    data: TelemetryCreate,
    db: Session = Depends(get_db),
    _: str = Depends(verify_api_key),
):
    tree = TreeTelemetry(
        aruco_id=data.aruco_id,
        latitude=data.latitude,
        longitude=data.longitude,
        disease=data.disease,
        confidence=data.confidence,
        image_url=data.image_url,
    )
    db.add(tree)
    db.flush()
    db.execute(
        text("""
            UPDATE tree_telemetry
            SET location = ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)
            WHERE id = :id
        """),
        {"lon": data.longitude, "lat": data.latitude, "id": tree.id},
    )
    db.commit()
    db.refresh(tree)
    return {"message": "Saved successfully", "id": tree.id}

# 2. GET TREES ALL INFO
# @router.get("/trees/all")
@router.get(
    "/trees/all",
    tags=["Trees"]
)
def get_diseased_trees(db: Session = Depends(get_db)):
    try:
        sql = text("""
            SELECT id, aruco_id, latitude, longitude, disease, confidence, image_url 
            FROM tree_telemetry 
            ORDER BY id DESC
        """)
        rows = db.execute(sql).mappings().all()
        
        result = []
        bucket_name = "pest-sample-bucket"
        
        for row in rows:
            data = dict(row)
            raw_image = data.get("image_url")
            # if raw_image:
            #     filename = raw_image.split("/")[-1]
            #     data["image_url"] = f"/api/v1/trees/images/{bucket_name}/{filename}"
            # result.append(data)

            # --- BỔ SUNG ĐIỀU KIỆN LỌC XỬ LÝ CHUỖI "string" ---
            if raw_image and raw_image.strip() != "string":
                filename = raw_image.split("/")[-1]
                # Kiểm tra nếu filename hợp lệ (không phải là "string")
                if filename != "string" and "." in filename:
                    data["image_url"] = f"/api/v1/trees/images/{bucket_name}/{filename}"
                else:
                    data["image_url"] = None
            else:
                data["image_url"] = None
                
            result.append(data)
            
        return result
    except Exception as e:
        return {"status": "error", "message": str(e)}

# 3. GET TREES IMAGES
@router.get("/trees/images/{bucket_name}/{object_name:path}", tags=["Trees"])
# @router.get("/api/v1/trees/images/{bucket_name}/{object_name:path}", tags=["Trees"])

def proxy_get_image(bucket_name: str, object_name: str):
    try:
        response = minio_client.get_object(bucket_name, object_name)
        image_bytes = io.BytesIO(response.read())
        response.close()
        response.release_conn()

        media_type = "image/jpeg" if object_name.lower().endswith(('.jpg', '.jpeg')) else "image/png"
        return StreamingResponse(image_bytes, media_type=media_type)
        
    except S3Error as e:
        raise HTTPException(status_code=404, detail=f"Không tìm thấy ảnh trong MinIO: {str(e)}")
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Lỗi Proxy MinIO: {str(e)}")
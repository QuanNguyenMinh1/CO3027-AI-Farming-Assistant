from app.services.minio_service import upload_image

url = upload_image(
    "tree001.jpg",
    "sample_images/tree001.jpg"
)

print(url)
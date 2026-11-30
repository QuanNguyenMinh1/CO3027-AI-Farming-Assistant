from minio import Minio

client = Minio(
    "localhost:9000",
    access_key="admin",
    secret_key="password123",
    secure=False
)

BUCKET_NAME = "tree-images"


def upload_image(object_name: str, file_path: str):
    client.fput_object(
        BUCKET_NAME,
        object_name,
        file_path
    )

    return f"http://localhost:9000/{BUCKET_NAME}/{object_name}"
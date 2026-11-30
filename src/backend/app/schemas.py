from pydantic import BaseModel


class TelemetryCreate(BaseModel):

    aruco_id: str

    latitude: float

    longitude: float

    disease: str

    confidence: float

    image_url: str
from typing import List, Optional
from pydantic import BaseModel


class TelemetryCreate(BaseModel):
    zone_id: int
    node_id: str
    soil_moisture: float
    temp: float
    recorded_at: Optional[str] = None


class CaretakerAssignRequest(BaseModel):
    requester_id: int
    requester_role: str  # "farmer" | "coopManager" | "coop_manager"
    caretaker_id: int
    assign: bool = True


class FieldLogCreate(BaseModel):
    id: Optional[str] = None
    zone_id: int
    zone_name: str
    author_id: int = 1
    author_name: str
    note: str
    image_data_urls: List[str] = []
    is_confirmed: bool = True


class MaterialImportItem(BaseModel):
    name: str
    category: str = "Phân bón"
    spec_unit: str
    ref_price: Optional[float] = None
    composition: str
    usage_guide: str
    source_name: str
    source_url: str = ""
    verified_at: str
    is_approved: bool = True


class AIQueryRequest(BaseModel):
    query: str
    user_id: int = 1
    role: str = ""
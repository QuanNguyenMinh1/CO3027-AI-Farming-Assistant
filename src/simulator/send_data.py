import requests
import random
import time

URL = "http://127.0.0.1:8000/api/v1/telemetry"

diseases = [
    "Healthy",
    "Anthracnose",
    "Leaf Spot",
    "Powdery Mildew"
]

while True:

    payload = {

        "aruco_id": f"TREE-{random.randint(1,30):03d}",

        "latitude": 10.812 + random.uniform(-0.001,0.001),

        "longitude":106.623 + random.uniform(-0.001,0.001),

        "disease": random.choice(diseases),

        "confidence": round(random.uniform(0.75,0.99),2),

        "image_url":"http://localhost/image.jpg"

    }

    r = requests.post(URL,json=payload)

    print(r.status_code,payload)

    time.sleep(5)
"""
Bộ giả lập gói tin IoT gửi trực tiếp vào POST /api/v1/telemetry của Nông Trợ AI.
Luôn gắn nhãn source_type="simulator" để phân biệt minh bạch với cảm biến thật.
"""
import argparse
import json
import os
import random
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone


def next_sample(mode: str, step: int):
    if mode == "dry":
        return round(random.uniform(42.0, 54.0), 1), round(random.uniform(31.5, 34.8), 1)
    if mode == "wet":
        return round(random.uniform(82.0, 90.0), 1), round(random.uniform(25.0, 27.5), 1)
    if mode == "normal":
        return round(random.uniform(64.0, 76.0), 1), round(random.uniform(27.0, 30.5), 1)
    # cycle: luân phiên khô -> ổn định -> ẩm cao để dễ demo cảnh báo
    phase = step % 6
    if phase in (0, 1):
        return round(random.uniform(46.0, 55.0), 1), round(random.uniform(32.0, 34.5), 1)
    if phase in (2, 3, 4):
        return round(random.uniform(64.0, 76.0), 1), round(random.uniform(27.5, 30.0), 1)
    return round(random.uniform(82.5, 88.0), 1), round(random.uniform(25.5, 27.0), 1)


def main():
    p = argparse.ArgumentParser(description="Giả lập cảm biến IoT Nông Trợ AI")
    p.add_argument("--url", default="http://localhost:8000/api/v1/telemetry")
    p.add_argument("--zone-id", type=int, default=101)
    p.add_argument("--node-id", default="NODE-01")
    p.add_argument("--device-token", default="")
    p.add_argument("--api-key", default=os.getenv("API_KEY", ""))
    p.add_argument("--mode", choices=["cycle", "normal", "dry", "wet"], default="cycle")
    p.add_argument("--interval", type=float, default=5.0)
    p.add_argument("--count", type=int, default=0, help="0 = chạy liên tục")
    args = p.parse_args()

    headers = {"Content-Type": "application/json"}
    if args.device_token:
        headers["X-Device-Token"] = args.device_token
    elif args.api_key:
        headers["X-API-Key"] = args.api_key
    else:
        raise SystemExit("Cần truyền --device-token (khuyên dùng) hoặc --api-key.")

    battery = 92
    step = 0
    while args.count == 0 or step < args.count:
        moisture, temp = next_sample(args.mode, step)
        if step > 0 and step % 10 == 0 and battery > 15:
            battery -= 1
        payload = {
            "zone_id": args.zone_id,
            "node_id": args.node_id,
            "soil_moisture": moisture,
            "temp": temp,
            "battery_pct": battery,
            "source_type": "simulator",
            "recorded_at": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        }
        req = urllib.request.Request(
            args.url,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:
                body = resp.read().decode("utf-8")
                print(f"[{step + 1}] {resp.status} moisture={moisture}% temp={temp}C bat={battery}% -> {body}")
        except urllib.error.HTTPError as e:
            print(f"[{step + 1}] HTTP {e.code}: {e.read().decode('utf-8', errors='replace')}")
        except Exception as e:
            print(f"[{step + 1}] ERR: {e}")

        step += 1
        if args.count == 0 or step < args.count:
            time.sleep(args.interval)


if __name__ == "__main__":
    main()
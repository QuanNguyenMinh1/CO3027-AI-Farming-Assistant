import urllib.request, json, os, shutil

SRC_CONFIG = os.path.join("src", "mobile", "assets", "config.json")
WEB_CONFIG = os.path.join("src", "mobile", "build", "web", "assets", "assets", "config.json")

def main():
    config_data = {
        "WEB_URL": "https://tracing-frame-backup.ngrok-free.dev",
        "BACKEND_URL": "http://localhost:8000",
        "MINIO_URL": "http://localhost:9000"
    }
    try:
        with urllib.request.urlopen("http://127.0.0.1:4040/api/tunnels", timeout=5) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            for t in data.get("tunnels", []):
                pub = t.get("public_url", "")
                addr = str(t.get("config", {}).get("addr", ""))
                if pub.startswith("https://"):
                    if "8000" in addr:
                        config_data["BACKEND_URL"] = pub
                    elif "9000" in addr:
                        config_data["MINIO_URL"] = pub
                    elif "59892" in addr:
                        config_data["WEB_URL"] = pub
    except Exception as e:
        print(f"[WARNING] Chua doc duoc Ngrok API: {e}")

    os.makedirs(os.path.dirname(SRC_CONFIG), exist_ok=True)
    with open(SRC_CONFIG, "w", encoding="utf-8") as f:
        json.dump(config_data, f, indent=2)

    if os.path.exists(os.path.dirname(WEB_CONFIG)):
        shutil.copyfile(SRC_CONFIG, WEB_CONFIG)

    print("[OK] Da cap nhat URL Ngrok vao config.json:")
    print(json.dumps(config_data, indent=2))

if __name__ == "__main__":
    main()

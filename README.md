# Nông Trợ AI (AI Farming Assistant)

Hệ thống hỗ trợ giám sát nông nghiệp thông minh, ghi nhận nhật ký thực địa đa ảnh (tối ưu hoạt động ngoại tuyến), chuẩn hóa đối chiếu vật tư và trợ lý AI có trích dẫn nguồn dữ liệu xác minh. Ứng dụng web được thiết kế tương thích (responsive) trên cả máy tính lẫn thiết bị di động theo Material 3, triển khai đóng gói bằng Docker và có thể vận hành trên Windows hoặc Raspberry Pi (`aarch64`).

* **Demo Public (qua Ngrok):** https://tracing-frame-backup.ngrok-free.dev/ *(bấm **Visit Site** ở màn hình chào Ngrok khi truy cập lần đầu)*
* **Video Demo vận hành toàn trình:** https://youtu.be/ua4Ov490ljQ
* **Kho mã nguồn (GitHub):** https://github.com/QuanNguyenMinh1/CO3027-E-Commerce
* **Tài liệu API (Swagger UI – OpenAPI v2.3.0):** `http://localhost:8000/docs`
* **Giao diện quản trị MinIO:** `http://localhost:9001/browser`

---

## Tính năng nổi bật

* **Giám sát khu vườn 5 phân hệ & Phân quyền RBAC (`owner` / `coopManager` / `caretaker`):**
  * 5 phân hệ điều hướng thích ứng (`NavigationRail` trên màn hình rộng `≥ 900px`, `NavigationBar` đáy trên điện thoại `< 600px`): **Khu vườn**, **Nhật ký**, **Tra cứu vật tư**, **Hỏi nhanh** *(ẩn với Caretaker)* và **Gói sử dụng** *(ẩn hoàn toàn với Caretaker)*.
  * 4 trạng thái thẻ khu vườn chống hiểu nhầm: **CHƯA GẮN CẢM BIẾN** (`--% / --°C`, viền xám xanh, không phát cảnh báo giả), **MẤT TÍN HIỆU / SỐ LIỆU CŨ** (`>60 phút`, xám), **CẦN KIỂM TRA** (cam) và **ỔN ĐỊNH** (độ ẩm chuẩn `60–80%`, xanh lá `#2E7D32`).
  * Tách bạch rõ nguồn dữ liệu (`source_type`): cảm biến thật (`iot_device`), dữ liệu mô phỏng (`simulator` — bật/tắt qua công tắc *Chế độ dữ liệu mẫu (Demo)* kèm banner cảnh báo xanh dương), nhập tay (`manual_input` — tím) và chưa có dữ liệu (`none`).
  * Hiển thị phần trăm pin (`battery_pct`), độ trễ đo và tự động làm mới dữ liệu mỗi **10 giây** (auto-polling) không cần tải lại trang.
  * 4 hộp thoại nghiệp vụ ngay trên thẻ khu: *Ghi nhật ký*, *Giao việc* (phân quyền Caretaker theo từng khu qua `assigned_caretaker_ids`), *Nhập số đo tay* và *Ghép cảm biến*.
* **Ghép nối cảm biến IoT & Xác thực `X-Device-Token`:**
  * Cấp, xoay hoặc thu hồi token riêng tiền tố `ntdev_***` (chỉ hiển thị **1 lần duy nhất** khi cấp; backend lưu mã băm `device_token_hash` 64 ký tự kèm `device_token_prefix`; token cũ bị vô hiệu hóa khi xoay/hủy).
  * Bảo vệ endpoint `POST /api/v1/telemetry` theo từng cặp `(zone_id, node_id)`; trả `HTTP 401` nếu token sai, đã thu hồi hoặc gửi lệch khu.
  * Đi kèm mã nguồn mô phỏng và phần cứng gợi ý trong `src/iot_simulator/` (`esp32_nongtroai.ino` cho ESP32 + cảm biến ẩm điện dung GPIO 34 + DHT22/AHT20 GPIO 15 và script `simulate_iot.py`).
* **Nhật ký canh tác đa ảnh & Hàng đợi ngoại tuyến (Offline-first):**
  * Chụp/tải nhiều ảnh hiện trường cùng lúc, tự động nén JPEG phía client (`maxWidth: 960px`, chất lượng `0.72`, `<500KB/ảnh`).
  * Sinh mã `client_uuid` duy nhất chống ghi trùng khi đồng bộ lại từ hàng đợi Offline; ảnh được lưu tách biệt trên **MinIO S3** (bucket `field-logs`, Docker Named Volume) và hiển thị qua FastAPI proxy thay vì lưu BLOB trong PostgreSQL.
* **Kho vật tư chuẩn hóa & Đối chiếu song song:**
  * Tích hợp trình lập lịch tự động chạy nền (`start_supply_scheduler`, chu kỳ **12 giờ**) trong `app.services.supply_crawler` để cập nhật dữ liệu vật tư.
  * Hiển thị huy hiệu **Quy cách** ngay cạnh đơn giá tham khảo, thành phần, công dụng, nguồn gốc, ngày xác minh và liên kết *Xem nguồn*.
  * Hỗ trợ trường giá rỗng (`nullable`): bản ghi từ nhà sản xuất không niêm yết giá (ví dụ ĐẦU TRÂU NPK 20-10-15, 16-16-13+TE của Bình Điền) hiển thị **Giá chưa công bố**, không tự suy diễn giá; sản phẩm có giá xác minh (ví dụ `SUMO CANXI-BO`, `chai 500 mL`, `110.000đ`, nguồn VTNN Nông Gia, ngày `20/12/2026`).
  * Hỗ trợ bảng đối chiếu song song 2 vật tư, tìm kiếm/lọc quy cách, nạp dữ liệu ETL (`POST /api/v1/supplies/import`) và thu thập dữ liệu (`POST /api/v1/supplies/crawl`).
* **Trợ lý AI có căn cứ (Grounded AI):**
  * Sử dụng **Google Gemini (`gemini-2.5-flash`)** kèm cơ chế Fallback nội bộ.
  * Đọc trực tiếp số đo mới nhất, `source_type`, `% pin` từng khu và kho vật tư; luôn gắn nhãn cố định *"Tổng hợp từ dữ liệu vườn & tài liệu nguồn"* kèm trích dẫn nguồn.
  * Rào chắn an toàn từ chối chỉ định liều lượng pha chế thuốc BVTV và sản phẩm ngoài kho dữ liệu.
* **Quản lý gói thuê bao & Tích hợp VNPAY Sandbox:**
  * 3 gói thuê bao phần mềm: *Dùng thử MVP 14 ngày (0đ)*, *Gói Nông hộ (99.000đ/tháng)* và *Gói Tổ chức/HTX (499.000đ/tháng, tối đa 6 khu)*; tách bạch chi phí phần mềm với ghi chú thiết bị/ưu đãi mô phỏng.
  * Luồng đối soát an toàn: tạo giao dịch `PENDING` (`vnp_amount = amount × 100`) → chuyển hướng **VNPAY Sandbox** → Return URL hiển thị chờ đối soát → IPN xác thực chữ ký HMAC-SHA512 và kiểm tra chống cộng trùng để chỉ xác nhận giao dịch đúng **1 lần**.

---

## Kiến trúc & Công nghệ

| Thành phần | Công nghệ / Dịch vụ | Vai trò & Cổng |
| :--- | :--- | :--- |
| **Frontend Web** | Flutter Web (Dart, Material 3) | Giao diện responsive, nén ảnh phía client, hàng đợi Offline; bản build (`src/mobile/build/web`) phục vụ trực tiếp qua FastAPI tại cổng `8000` |
| **Backend API** | FastAPI, Pydantic, SQLAlchemy | REST API v2.3.0 (`/api/v1`), Auth, RBAC, telemetry, proxy ảnh MinIO, ETL vật tư, Grounded AI, VNPAY Billing (cổng `8000`) |
| **Cơ sở dữ liệu** | PostgreSQL 16 (`nongtroai_db`) | Lưu trữ tài khoản (`user_accounts`), khu vực (`farm_zones`), chuỗi số đo (`telemetry_records`), nhật ký (`field_logs`), vật tư (`agri_supplies`) và giao dịch (`subscription_transactions`) — cổng `5432` |
| **Lưu trữ ảnh** | MinIO Object Storage *(bucket `field-logs`)* | Lưu ảnh hiện trường qua Docker Named Volume (`zone_{zone_id}/{uuid}.{ext}`) — API `9000`, Console `9001` |
| **Trợ lý AI** | Google Gemini (`gemini-2.5-flash`) + Fallback nội bộ | Tổng hợp số đo khu vườn, `% pin`, `source_type` và kho vật tư có trích dẫn nguồn |
| **Thanh toán** | VNPAY Sandbox (HMAC-SHA512 + IPN) | Thanh toán gói thuê bao thử nghiệm với cơ chế chống xác nhận trùng |
| **IoT Simulator** | Python (`simulate_iot.py`) / ESP32 (`.ino`) | Giả lập hoặc nạp dữ liệu cảm biến thật qua header `X-Device-Token` |
| **Đóng gói & Public** | Docker Compose & Ngrok | Đóng gói 3 container (`nongtroai_backend`, `nongtroai_postgres`, `nongtroai_minio`) và xuất bản HTTPS qua Ngrok |

---

## Cấu trúc thư mục

```text
CO3027-AI-Farming-Assistant/
├── src/
│   ├── backend/
│   │   └── app/
│   │       ├── routers/
│   │       │   ├── auth_billing.py      # Auth (register/login/me/logout) & VNPAY Billing
│   │       │   └── telemetry.py         # Telemetry, Zones & RBAC, Field Logs, Supplies ETL, AI
│   │       ├── services/
│   │       │   ├── minio_service.py     # Kết nối lưu trữ & tải ảnh MinIO S3 (bucket field-logs)
│   │       │   └── supply_crawler.py    # Thu thập & chuẩn hóa dữ liệu vật tư (chạy nền 12h/lần)
│   │       ├── database.py
│   │       ├── main.py                  # Khởi tạo FastAPI v2.3.0, schema migration, seed & IPN
│   │       ├── models.py                # Mô hình dữ liệu nongtroai_db
│   │       ├── schemas.py
│   │       └── security.py
│   ├── docker/
│   │   └── docker-compose.yml           # Cấu hình Postgres, MinIO và Backend
│   ├── iot_simulator/
│   │   ├── esp32_nongtroai.ino          # Firmware mẫu ESP32 (GPIO 34 / GPIO 15) gửi X-Device-Token
│   │   └── simulate_iot.py              # Script Python giả lập gửi telemetry định kỳ
│   └── mobile/
│       ├── assets/
│       │   └── config.json              # Cấu hình WEB_URL, BACKEND_URL, MINIO_URL
│       ├── lib/
│       │   ├── models/                  # Dữ liệu mô hình
│       │   ├── screens/                 # Màn hình chính
│       │   ├── services/                # Gọi REST API & Offline queue
│       │   └── main.dart
│       └── build/web/                   # Bản build tĩnh Flutter Web gắn trực tiếp vào backend
├── backup_data.sql                      # Dữ liệu SQL sao lưu / khởi tạo
├── start_nongtrai.bat                   # Script khởi động nhanh trên Windows (Docker + Ngrok)
├── sync_dns.py                          # Tự động đồng bộ URL HTTPS từ Ngrok API vào config.json
├── web_proxy.py                         # Proxy phụ trợ cho môi trường triển khai
├── .gitignore
└── README.md
```

*(Ghi chú: tệp `ngrok.yml` chứa authtoken cá nhân chỉ lưu cục bộ và **không** được commit lên kho mã nguồn. Router cũ `marketplace.py` đã được gỡ bỏ khỏi dự án vì không còn thuộc phạm vi 5 phân hệ hiện tại.)*

---

## Hướng dẫn cài đặt & Chạy hệ thống

### 1. Yêu cầu môi trường
* **Docker** & **Docker Compose**
* **Flutter SDK** *(chỉ cần khi chỉnh sửa và build lại giao diện Web)*
* **Python 3** *(tùy chọn, dùng khi chạy `simulate_iot.py` hoặc `sync_dns.py`)*
* **Ngrok** *(tùy chọn, dùng khi public cho thiết bị ngoài mạng truy cập)*

### 2. Cấu hình URL kết nối (`config.json`)
Chỉnh sửa tệp `src/mobile/assets/config.json`:

* **Chạy cục bộ (localhost):**
  ```json
  {
    "WEB_URL": "http://localhost:8000",
    "BACKEND_URL": "http://localhost:8000",
    "MINIO_URL": "http://localhost:9000"
  }
  ```
* **Chạy public qua Ngrok:** thay `WEB_URL` và `BACKEND_URL` bằng tên miền HTTPS Ngrok của bạn (hoặc chạy `python sync_dns.py` sau khi bật Ngrok để tự động đồng bộ).

Nếu có thay đổi mã nguồn Flutter hoặc `config.json`, build lại web tại `src/mobile`:

```bash
cd src/mobile
flutter build web --no-wasm-dry-run
```

### 3. Khởi động bằng Docker Compose
Từ thư mục `src/docker`:

```bash
cd src/docker
docker compose up -d --build
docker compose ps
```

Đảm bảo cả 3 container đều ở trạng thái `Up`:
* `nongtroai_postgres` (`5432`)
* `nongtroai_minio` (`9000`, `9001`)
* `nongtroai_backend` (`8000`)

Sau đó truy cập:
* Ứng dụng Web: `http://localhost:8000`
* Swagger API Docs (OpenAPI v2.3.0): `http://localhost:8000/docs`
* MinIO Console: `http://localhost:9001/browser`

*(Dữ liệu khởi tạo mặc định trong `main.py` tự động tạo 4 khu vườn `id` 101–104 ở trạng thái `source_type="none"` nếu bảng `farm_zones` đang trống.)*

### 4. Chạy giả lập cảm biến IoT (`simulate_iot.py`)
1. Đăng nhập tài khoản **Chủ hộ** hoặc **Quản lý HTX**, mở thẻ khu vườn → bấm **Ghép cảm biến** → nhập `node_id` (VD: `NODE-01`) → sao chép mã `ntdev_***` *(chỉ hiện 1 lần)*.
2. Chạy script gửi dữ liệu từ thư mục `src/iot_simulator/` (dùng `http://127.0.0.1:8000` trên Windows):
   ```bash
   python simulate_iot.py --interval 5
   ```
   *(Lưu ý kỹ thuật trên Windows: gửi tới `http://localhost:8000` có thể bị trễ ~15–16 giây/gói do phân giải loopback; dùng **`http://127.0.0.1:8000`** giúp đạt đúng chu kỳ ~5,08 giây/gói.)*

### 5. Xuất bản ra Internet bằng Ngrok
1. Tạo tệp `ngrok.yml` cục bộ (đảm bảo đã có trong `.gitignore`) với authtoken cá nhân:
   ```yaml
   version: "2"
   authtoken: <YOUR_NGROK_AUTHTOKEN>

   tunnels:
     nongtroai_app:
       proto: http
       addr: 8000
       hostname: <YOUR_DOMAIN>.ngrok-free.dev
   ```
2. Khởi động đường hầm:
   * **Windows:** chạy `start_nongtrai.bat` hoặc `ngrok http --url=<YOUR_DOMAIN>.ngrok-free.dev 8000`
   * **Linux / Raspberry Pi:**
     ```bash
     nohup ngrok start --config=ngrok.yml nongtroai_app > ngrok.log 2>&1 &
     python3 sync_dns.py
     ```

### 6. Lưu ý khi triển khai trên Raspberry Pi (`aarch64`)
Nếu thiết bị ARM64 bị hạn chế tải một số image mặc định từ Docker Hub (ví dụ `minio/minio`), có thể cập nhật `image:` trong `src/docker/docker-compose.yml` sang image ARM64 sẵn có (như `chainguard/minio:latest` và `imresamu/postgis:16-3.4`) trước khi chạy `docker compose up -d --build`.

---

## Danh sách API chính (OpenAPI v2.3.0)

| Nhóm | Phương thức & Endpoint | Mô tả chính |
| :--- | :--- | :--- |
| **Auth** | `POST /api/v1/auth/register`, `login`, `logout` | Đăng ký, đăng nhập và đăng xuất |
| **Auth** | `GET /api/v1/auth/me` · `PUT /api/v1/auth/change-password` | Xem vai trò/gói hiện tại và đổi mật khẩu |
| **Telemetry** | `POST /api/v1/telemetry` | Nạp độ ẩm, nhiệt độ, `battery_pct` từ IoT *(header `X-Device-Token`, khớp `(zone_id, node_id)`)* |
| **Telemetry** | `GET /api/v1/zones/{zone_id}/telemetry` | Xem chuỗi lịch sử số đo của khu vực |
| **Telemetry** | `POST /api/v1/zones/{zone_id}/manual-reading` | Ghi số đo thủ công (`source_type = manual_input`) |
| **Zones & RBAC** | `GET /api/v1/zones` · `POST /api/v1/zones` | Liệt kê / tạo khu vườn theo giới hạn gói thuê bao |
| **Zones & RBAC** | `GET /api/v1/zones/{zone_id}/status` | Xem trạng thái khu vực & cờ dữ liệu cũ (`>60 phút`) |
| **Zones & RBAC** | `POST /api/v1/zones/demo-mode` | Bật/tắt Chế độ dữ liệu mẫu (Demo) cho Chủ hộ/HTX |
| **Zones & RBAC** | `POST / DELETE /api/v1/zones/{zone_id}/device-token` | Cấp/xoay hoặc thu hồi `X-Device-Token` của cảm biến |
| **Zones & RBAC** | `GET /api/v1/caretakers` · `POST /api/v1/zones/{zone_id}/assign-caretaker` | Lấy danh sách & gán/gỡ Caretaker theo khu (`403` sai quyền, `404` sai khu) |
| **Field Logs** | `POST /api/v1/field-logs` · `GET /api/v1/field-logs` | Tạo (chống trùng Offline qua `client_uuid`) và xem nhật ký thực địa |
| **Field Logs** | `GET /api/v1/field-logs/images/{bucket_name}/{object_name}` | Stream ảnh thực địa từ MinIO S3 (`field-logs`) về giao diện |
| **Materials** | `GET /api/v1/supplies` · `POST /api/v1/supplies/crawl` | Tra cứu danh mục vật tư chuẩn hóa & kích hoạt thu thập dữ liệu |
| **Materials ETL** | `POST /api/v1/supplies/import` | Nhập/cập nhật hàng loạt vật tư đã chuẩn hóa |
| **Grounded AI** | `POST /api/v1/ai/query` | Hỏi nhanh có căn cứ dữ liệu vườn & kho vật tư; chặn liều BVTV & SP ngoài kho |
| **Billing** | `POST /api/v1/billing/vnpay/create` | Khởi tạo giao dịch `PENDING` và sinh URL thanh toán VNPAY Sandbox |
| **Billing** | `GET /api/v1/vnpay/return` · `GET /api/v1/vnpay/ipn` | Return URL chờ đối soát & IPN xác thực HMAC-SHA512 chống xác nhận trùng |
| **Billing** | `GET /api/v1/billing/transactions` (`/{txn_ref}`) | Xem lịch sử / chi tiết giao dịch thuê bao |
| **Billing** | `POST /api/v1/billing/transactions/{txn_ref}/cancel` | Hủy giao dịch đang ở trạng thái `PENDING` |

### Ví dụ nạp dữ liệu vật tư (PowerShell UTF-8)

```powershell
$OutputEncoding = [System.Text.Encoding]::UTF8
'[{"name":"SUMO CANXI-BO","category":"Phân bón lá","spec_unit":"chai 500 mL","ref_price":110000,"composition":"Canxi - Bo","usage_guide":"Xem trên nhãn nhà sản xuất.","source_name":"VTNN Nông Gia","source_url":"https://example.com","verified_at":"20/12/2026"}]' | curl.exe -X POST "http://127.0.0.1:8000/api/v1/supplies/import" -H "Content-Type: application/json" --data-binary "@-"
```

*(Lưu ý: kiểm tra tên trường JSON đầu vào thực tế của `POST /api/v1/supplies/import` trên Swagger `/docs` trước khi nạp; đối với vật tư nhà sản xuất không công bố giá như Bình Điền, truyền `null` cho trường giá để hệ thống hiển thị **Giá chưa công bố**.)*

---

## Vai trò & Tài khoản trải nghiệm

* **Chủ nông hộ (`owner`):** xem khu sở hữu, thêm khu, bật/tắt Demo, ghép cảm biến, giao việc Caretaker, ghi nhật ký, tra cứu vật tư, dùng *Hỏi nhanh* và *Gói sử dụng*.
* **Quản lý HTX (`coopManager`):** giám sát toàn bộ khu thuộc quản lý, phân quyền nhân sự, ghép cảm biến và quản lý gói thuê bao tổ chức.
* **Nhân sự chăm sóc (`caretaker`):** chỉ xem khu được phân công, nhập số đo tay, ghi nhật ký đa ảnh và tra cứu vật tư *(ẩn tab Hỏi nhanh, Gói sử dụng và các nút quản trị)*.

---

## Lưu ý bảo mật & giới hạn bản demo

* **Không commit** tệp `ngrok.yml` chứa `authtoken` thật, tệp `.env` hoặc khóa API Gemini / VNPAY lên kho mã nguồn công khai.
* Thay đổi thông tin đăng nhập mặc định của **MinIO** (`MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`), **PostgreSQL**, cũng như đặt biến môi trường `VNPAY_HASH_SECRET` trước khi triển khai ngoài phạm vi học thuật/demo.
* Thanh toán trong bản hiện tại sử dụng **VNPAY Sandbox** (tiền giả lập). Trong `main.py`, callback `GET /api/v1/vnpay/ipn` hiện đang lưu danh sách mã giao dịch đã xác nhận trong bộ nhớ (`SETTLED_TXNS`) để mô phỏng chống cộng trùng và cần kết nối trực tiếp cột `is_settled` trong PostgreSQL khi đưa vào vận hành thực tế.
* Cấu hình `CORSMiddleware` (`allow_origins=["*"]`) và handler lỗi chi tiết hiện phục vụ gỡ lỗi cục bộ; cần siết lại origin cụ thể và ẩn chi tiết ngoại lệ trên môi trường production.
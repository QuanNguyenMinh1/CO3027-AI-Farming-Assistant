# Nông Trợ AI (AI Farming Assistant)

Hệ thống hỗ trợ giám sát nông nghiệp thông minh, ghi nhận nhật ký thực địa đa ảnh (tối ưu hoạt động ngoại tuyến), chuẩn hóa đối chiếu vật tư và trợ lý AI có trích dẫn nguồn dữ liệu xác minh. Ứng dụng web được thiết kế tương thích hoàn toàn (responsive) trên cả máy tính lẫn thiết bị di động, triển khai đóng gói bằng Docker và có thể vận hành trên máy tính Windows hoặc Raspberry Pi (`aarch64`).

* **Demo Public (qua Ngrok):** `https://tracing-frame-backup.ngrok-free.dev` *(bấm **Visit Site** ở màn hình chào Ngrok khi truy cập lần đầu)*
* **Tài liệu API (Swagger UI):** `http://localhost:8000/docs`
* **Giao diện quản trị MinIO:** `http://localhost:9001/browser`

---

## Tính năng nổi bật

* **Giám sát khu vực & Phân quyền RBAC:**
  * Phân tách 3 vai trò: **Chủ nông hộ (B2C)**, **Nhân công chăm sóc (Caretaker)** và **Quản lý HTX (B2B)**.
  * Cho phép Chủ hộ và Quản lý HTX chỉ định trực tiếp nhân công phụ trách theo từng khu vực canh tác.
  * Hiển thị chỉ số độ ẩm đất, nhiệt độ không khí, ngưỡng tiêu chuẩn và 3 trạng thái cảnh báo: *Cần kiểm tra thực địa*, *Dữ liệu cũ (>60 phút)* và *Trạng thái ổn định*.
* **Nhật ký canh tác đa ảnh & Hàng đợi ngoại tuyến (Offline-first):**
  * Cho phép chụp/tải nhiều ảnh hiện trường cùng lúc, tự động nén ảnh trên trình duyệt (`maxWidth: 960px`, JPEG chất lượng `0.72`, `<500KB/ảnh`).
  * Khi ngoại tuyến, nhật ký và ảnh được lưu đệm cục bộ trên thiết bị và tự động đồng bộ lên **MinIO** (bucket `field-logs`) ngay khi có kết nối mạng.
* **Kho vật tư chuẩn hóa & Đối chiếu song song:**
  * Lưu trữ 12 vật tư nông nghiệp đã xác minh nguồn gốc, hỗ trợ tìm kiếm theo tên/công dụng và lọc theo quy cách đóng gói (`Bao 25kg`, `Gói 20g`, `Gói 10g`, `Gói 1kg`, `Chai 500ml`).
  * Bảng đối chiếu song song 2 vật tư kèm cảnh báo nổi bật khi khác quy cách đóng gói; hỗ trợ nạp/cập nhật dữ liệu hàng loạt qua API ETL (`POST /api/v1/supplies/import`).
* **Trợ lý AI có căn cứ (Grounded AI):**
  * Tra cứu độ ẩm đất thực tế theo đúng phạm vi khu vực tài khoản được phân quyền và trả lời thông tin vật tư kèm nguồn, ngày xác minh.
  * Từ chối an toàn các câu hỏi yêu cầu tự chỉ định liều lượng pha chế thuốc bảo vệ thực vật/hóa chất hoặc thông tin chưa có trong dữ liệu đã kiểm duyệt.
* **Quản lý gói dịch vụ & Thanh toán VNPAY (mô phỏng):**
  * Hỗ trợ các gói: *Dùng thử 14 ngày (0đ)*, *Nông hộ B2C (99.000đ/tháng)*, *Tổ chức/HTX B2B (499.000đ/tháng)*, *Ưu đãi tháng đầu (79.000đ/tháng)* và tham khảo bộ cảm biến (*1.500.000đ/bộ*).
  * Mô phỏng quy trình thanh toán VNPAY kèm mã giao dịch, đối soát trạng thái (`PENDING`, `PAID`, `CANCELLED`) và lịch sử thanh toán.
* **Giao diện Responsive cho di động & máy tính:**
  * Tự động chuyển đổi giữa `NavigationRail` (màn hình rộng `≥ 900px`) và thanh `NavigationBar` đáy (điện thoại `< 600px`), tối ưu vùng chạm, bảng vuốt ngang và hộp thoại trên màn hình nhỏ.

---

## 🛠 Kiến trúc & Công nghệ

| Thành phần | Công nghệ / Dịch vụ | Vai trò & Cổng |
| :--- | :--- | :--- |
| **Frontend Web** | Flutter Web (Dart) | Giao diện người dùng responsive, nén ảnh phía client; bản build (`src/mobile/build/web`) được phục vụ trực tiếp qua FastAPI tại cổng `8000` |
| **Backend API** | FastAPI, Pydantic, SQLAlchemy | Xử lý REST API (`/api/v1`), phân quyền RBAC, proxy ảnh MinIO, trợ lý AI có căn cứ (cổng `8000`) |
| **Cơ sở dữ liệu** | PostgreSQL 16 *(hoặc `imresamu/postgis:16-3.4` trên Pi)* | Lưu trữ khu vực, bản ghi cảm biến, nhật ký, danh mục vật tư chuẩn hóa (cổng `5432`) |
| **Lưu trữ ảnh** | MinIO Object Storage *(bucket `field-logs`)* | Lưu trữ ảnh hiện trường dạng `zone_{zone_id}/{uuid}.{ext}` (API `9000`, Console `9001`) |
| **Đóng gói & Public** | Docker Compose & Ngrok | Đóng gói 3 container (`nongtroai_backend`, `nongtroai_postgres`, `nongtroai_minio`) và xuất bản HTTPS qua đường hầm Ngrok |

---

## Cấu trúc thư mục

```text
AI_Farming_Assistant/
├── src/
│   ├── backend/
│   │   └── app/
│   │       ├── routers/
│   │       │   └── telemetry.py         # REST API: telemetry, RBAC, field-logs, MinIO, supplies ETL, AI
│   │       ├── database.py
│   │       ├── models.py
│   │       ├── security.py
│   │       └── main.py
│   ├── docker/
│   │   └── docker-compose.yml           # Cấu hình Postgres, MinIO và Backend
│   └── mobile/
│       ├── assets/
│       │   └── config.json              # Cấu hình WEB_URL, BACKEND_URL, MINIO_URL
│       ├── lib/
│       │   ├── models/nong_tro_models.dart
│       │   ├── services/nong_tro_service.dart
│       │   ├── screens/nong_tro_ai_home.dart
│       │   └── main.dart
│       └── build/web/                   # Bản build tĩnh Flutter Web gắn trực tiếp vào backend
├── sync_dns.py                          # Tự động đồng bộ URL HTTPS từ Ngrok API vào config.json
├── start_nongtrai.bat                   # Script khởi động nhanh trên Windows (Docker + Ngrok)
├── ngrok.yml.example                    # File cấu hình mẫu cho Ngrok (không commit authtoken thật)
└── README.md
```

---

## Hướng dẫn cài đặt & Chạy hệ thống

### 1. Yêu cầu môi trường
* **Docker** & **Docker Compose**
* **Flutter SDK** *(chỉ cần khi muốn chỉnh sửa và build lại giao diện Web)*
* **Ngrok** *(tùy chọn, dùng khi muốn public cho thiết bị ngoài mạng truy cập)*
* **Python 3** *(tùy chọn, dùng khi chạy `sync_dns.py`)*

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
* **Chạy public qua Ngrok:** thay `WEB_URL` và `BACKEND_URL` bằng tên miền HTTPS Ngrok của bạn (hoặc chạy `python sync_dns.py` sau khi bật Ngrok để tự động cập nhật cả tệp nguồn lẫn bản `build/web`).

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

Đảm bảo cả 3 container sau đều ở trạng thái `Up`:
* `nongtroai_postgres` (`5432`)
* `nongtroai_minio` (`9000`, `9001`)
* `nongtroai_backend` (`8000`)

Sau đó truy cập:
* Ứng dụng Web: `http://localhost:8000`
* Swagger API Docs: `http://localhost:8000/docs`
* MinIO Console: `http://localhost:9001/browser`

### 4. Xuất bản ra Internet bằng Ngrok
1. Tạo tệp `ngrok.yml` từ mẫu `ngrok.yml.example` và điền authtoken cá nhân:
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
   * **Windows:** chạy tệp `start_nongtrai.bat` hoặc mở terminal chạy `ngrok http --url=<YOUR_DOMAIN>.ngrok-free.dev 8000`
   * **Linux / Raspberry Pi:**
     ```bash
     nohup ngrok start --config=ngrok.yml nongtroai_app > ngrok.log 2>&1 &
     python3 sync_dns.py
     ```

### 5. Lưu ý khi triển khai trên Raspberry Pi (`aarch64`)
Trên thiết bị ARM64 bị hạn chế tải một số image mặc định từ Docker Hub (ví dụ `minio/minio`), có thể cập nhật `image:` trong `src/docker/docker-compose.yml` sang image ARM64 sẵn có như `chainguard/minio:latest` và `imresamu/postgis:16-3.4` trước khi chạy `docker compose up -d --build`.

---

## 🔌 Danh sách API chính

| Phương thức | Endpoint | Mô tả |
| :--- | :--- | :--- |
| `POST` | `/api/v1/telemetry` | Nhận dữ liệu độ ẩm đất & nhiệt độ từ cảm biến IoT *(yêu cầu API key)* |
| `GET` | `/api/v1/zones/{zone_id}/status` | Xem trạng thái khu vực theo kiểm tra quyền truy cập RBAC (`user_id`, `role`) |
| `POST` | `/api/v1/zones/{zone_id}/assign-caretaker` | Chủ hộ / Quản lý HTX phân quyền hoặc gỡ quyền nhân công chăm sóc |
| `POST` | `/api/v1/field-logs` | Tạo nhật ký canh tác, giải mã đa ảnh Base64 và đẩy lên MinIO (`field-logs`) |
| `GET` | `/api/v1/field-logs/images/{bucket_name}/{object_name}` | Tải và stream ảnh thực địa từ MinIO về giao diện |
| `POST` | `/api/v1/supplies/import` | Nhập/cập nhật danh sách vật tư nông nghiệp đã chuẩn hóa |
| `POST` | `/api/v1/ai/query` | Truy vấn trợ lý AI có căn cứ dữ liệu cảm biến & vật tư kèm nguồn xác minh |

### Ví dụ nạp dữ liệu vật tư (PowerShell UTF-8)

```powershell
$OutputEncoding = [System.Text.Encoding]::UTF8
'[{"name":"Phân bón NPK Đầu Trâu 20-20-15+TE","category":"Phân bón","spec_unit":"Bao 25kg","ref_price":465000,"composition":"Đạm 20%, Lân 20%, Kali 15%, TE","usage_guide":"Bón thúc giai đoạn ra hoa và nuôi trái.","source_name":"Danh mục Cục BVTV & Bảng giá Bình Điền Q4/2026","source_url":"[https://binhdien.com](https://binhdien.com)","verified_at":"15/11/2026"}]' | curl.exe -X POST "[http://127.0.0.1:8000/api/v1/supplies/import](http://127.0.0.1:8000/api/v1/supplies/import)" -H "Content-Type: application/json" --data-binary "@-"
```

---

## Tài khoản trải nghiệm nhanh (chuyển vai trò trên góc phải thanh trên)

* **Anh Nguyễn Văn Ba** — Chủ nông hộ (`B2C`): theo dõi khu vực sở hữu, phân quyền nhân công, hỏi AI và quản lý gói dịch vụ.
* **Chị Lê Thị Lan** / **Anh Phạm Văn Hùng** — Nhân công chăm sóc (`Caretaker`): chỉ xem và ghi nhật ký tại khu vực được phân công.
* **Ông Trần Minh Tuấn** — Giám đốc HTX (`B2B`): giám sát toàn bộ khu vực và quản lý phân quyền nhân sự.

---

## Lưu ý bảo mật

* Không commit tệp `ngrok.yml` chứa `authtoken` thật hoặc tệp `.env` lên repository công khai.
* Thay đổi thông tin đăng nhập mặc định của **MinIO** (`MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`) và **PostgreSQL** qua biến môi trường khi triển khai ngoài môi trường học thuật/demo.
* Luồng thanh toán VNPAY trong phiên bản hiện tại là **mô phỏng** phục vụ kiểm thử và báo cáo đồ án.
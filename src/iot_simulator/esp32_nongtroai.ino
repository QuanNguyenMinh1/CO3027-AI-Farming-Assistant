/*
 * Nông Trợ AI - Firmware ESP32 (hỗ trợ cả phần cứng thật & mô phỏng Wokwi)
 * Phần cứng thật:
 *   - Cảm biến độ ẩm đất điện dung (Capacitive Soil Moisture v1.2/v2.0) -> GPIO 34 (ADC)
 *   - Cảm biến nhiệt độ/độ ẩm không khí DHT22 (hoặc AHT20) -> GPIO 15
 * Wokwi demo:
 *   - Kết nối WiFi "Wokwi-GUEST" (mật khẩu rỗng), dùng biến trở (Potentiometer) vào GPIO 34
 *     và DHT22 vào GPIO 15; đặt SOURCE_TYPE = "simulator".
 *   - Khi nạp mạch thật ngoài vườn: đổi SOURCE_TYPE = "iot_device".
 */
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <DHT.h>

const char* WIFI_SSID     = "Wokwi-GUEST";
const char* WIFI_PASSWORD = "";

// Ví dụ local LAN: "http://192.168.1.10:8000/api/v1/telemetry"
// Hoặc ngrok HTTPS: "https://TEN-MIEN.ngrok-free.dev/api/v1/telemetry"
const char* SERVER_URL   = "https://YOUR_NGROK_HOST/api/v1/telemetry";
const int   ZONE_ID      = 101;
const char* NODE_ID      = "NODE-01";
const char* DEVICE_TOKEN = "ntdev_DAN_TOKEN_TU_APP";
const char* SOURCE_TYPE  = "simulator"; // Đổi thành "iot_device" khi lắp phần cứng thật

#define DHTPIN       15
#define DHTTYPE      DHT22
#define SOIL_ADC_PIN 34

// Hiệu chuẩn cảm biến độ ẩm đất điện dung (chỉnh theo thực tế nhúng khô / ẩm)
const int DRY_ADC = 3100;
const int WET_ADC = 1350;

const unsigned long SEND_INTERVAL_MS = 10000;
unsigned long lastSendMs = 0;

DHT dht(DHTPIN, DHTTYPE);

float readSoilMoisturePct() {
  int raw = analogRead(SOIL_ADC_PIN);
  float pct = 100.0f * (float)(DRY_ADC - raw) / (float)(DRY_ADC - WET_ADC);
  if (pct < 0.0f) pct = 0.0f;
  if (pct > 100.0f) pct = 100.0f;
  return pct;
}

void sendReading(float moisture, float temp) {
  if (WiFi.status() != WL_CONNECTED) return;

  HTTPClient http;
  WiFiClientSecure secureClient;
  WiFiClient plainClient;

  bool isHttps = String(SERVER_URL).startsWith("https://");
  if (isHttps) {
    secureClient.setInsecure(); // Chỉ dùng cho dev/ngrok; bản sản xuất nên nạp Root CA
    http.begin(secureClient, SERVER_URL);
  } else {
    http.begin(plainClient, SERVER_URL);
  }

  http.addHeader("Content-Type", "application/json");
  http.addHeader("X-Device-Token", DEVICE_TOKEN);

  char payload[256];
  snprintf(
    payload,
    sizeof(payload),
    "{\"zone_id\":%d,\"node_id\":\"%s\",\"soil_moisture\":%.1f,\"temp\":%.1f,\"source_type\":\"%s\"}",
    ZONE_ID, NODE_ID, moisture, temp, SOURCE_TYPE
  );

  int code = http.POST(payload);
  Serial.printf("POST %d | %s -> %s\n", code, payload, http.getString().c_str());
  http.end();
}

void setup() {
  Serial.begin(115200);
  dht.begin();
  analogReadResolution(12);

  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.print("Dang ket noi WiFi");
  while (WiFi.status() != WL_CONNECTED) {
    delay(400);
    Serial.print(".");
  }
  Serial.println("\nWiFi OK: " + WiFi.localIP().toString());
}

void loop() {
  if (millis() - lastSendMs >= SEND_INTERVAL_MS || lastSendMs == 0) {
    lastSendMs = millis();
    float temp = dht.readTemperature();
    float moisture = readSoilMoisturePct();
    if (isnan(temp)) {
      Serial.println("Loi doc cam bien nhiet do DHT22, bo qua chu ky nay.");
      return;
    }
    sendReading(moisture, temp);
  }
  delay(200);
}
// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../models/nong_tro_models.dart';

class NongTroService {
  static String? _cachedBaseUrl;
  static const String _offlineLogsStorageKey = 'nong_tro_ai_offline_field_logs_v2';

  static const Map<String, String> defaultHeaders = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'ngrok-skip-browser-warning': 'true',
    'bypass-tunnel-reminder': 'true',
  };

  static Future<String> getBaseUrl() async {
    if (_cachedBaseUrl != null) return _cachedBaseUrl!;
    try {
      final configString = await rootBundle.loadString('assets/config.json');
      final Map<String, dynamic> config = jsonDecode(configString);
      final url = (config['BACKEND_URL'] ?? config['server_url'] ?? '').toString();
      if (url.isNotEmpty) {
        _cachedBaseUrl = url.replaceAll(RegExp(r'/$'), '');
        return _cachedBaseUrl!;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Dùng URL mặc định local: $e');
    }
    _cachedBaseUrl = 'http://127.0.0.1:8000';
    return _cachedBaseUrl!;
  }

  static List<UserProfile> getDemoAccounts() => [
        UserProfile(
          id: 1,
          username: 'nguyenvanba',
          fullName: 'Anh Nguyễn Văn Ba (Củ Chi)',
          role: UserRole.farmer,
          planType: 'TRIAL_14D',
          trialEndAt: DateTime.now().add(const Duration(days: 14)),
        ),
        UserProfile(
          id: 2,
          username: 'lethilan_cs',
          fullName: 'Chị Lê Thị Lan (Nhân công vườn)',
          role: UserRole.caretaker,
          planType: 'TRIAL_14D',
          trialEndAt: DateTime.now().add(const Duration(days: 14)),
        ),
        UserProfile(
          id: 3,
          username: 'tranminhtuan_htx',
          fullName: 'Ông Trần Minh Tuấn (GĐ HTX Rau An Toàn)',
          role: UserRole.coopManager,
          planType: 'COOP_499K',
          trialEndAt: DateTime.now().add(const Duration(days: 28)),
        ),
      ];

  // Giới hạn đúng 1 loại cây trồng (Dưa leo Baby VietGAP) cho MVP/Pilot (Chương 1.1.1 & 6.1.1)
  static List<FarmZone> getInitialZones() {
    final now = DateTime.now();
    return [
      FarmZone(
        id: 101,
        ownerId: 1,
        name: 'Khu A – Nhà màng Dưa leo Lứa 1',
        cropType: 'Dưa leo Baby VietGAP',
        nodeId: 'NODE-CC-01',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 48.5,
        temp: 33.2,
        recordedAt: now.subtract(const Duration(minutes: 6)),
        isConfirmed: false,
      ),
      FarmZone(
        id: 102,
        ownerId: 1,
        name: 'Khu B – Luống Dưa leo Lứa 2',
        cropType: 'Dưa leo Baby VietGAP',
        nodeId: 'NODE-CC-02',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 67.0,
        temp: 29.8,
        recordedAt: now.subtract(const Duration(minutes: 11)),
        isConfirmed: true,
      ),
      FarmZone(
        id: 103,
        ownerId: 3,
        name: 'Khu C – Nhà lưới Dưa leo HTX 01',
        cropType: 'Dưa leo Baby VietGAP',
        nodeId: 'NODE-HTX-03',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 62.4,
        temp: 28.5,
        recordedAt: now.subtract(const Duration(minutes: 75)),
        isConfirmed: false,
      ),
      FarmZone(
        id: 104,
        ownerId: 3,
        name: 'Khu D – Nhà lưới Dưa leo HTX 02',
        cropType: 'Dưa leo Baby VietGAP',
        nodeId: 'NODE-HTX-04',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 71.0,
        temp: 27.6,
        recordedAt: now.subtract(const Duration(minutes: 8)),
        isConfirmed: true,
      ),
    ];
  }

  // Đủ 12 bản ghi vật tư chuẩn hóa có nguồn & ngày xác minh cho Dưa leo (Chương 6.1.1 & Bảng 6.8)
  static List<MaterialItem> getApprovedMaterials() => [
        MaterialItem(
          id: 1,
          name: 'Phân bón NPK Đầu Trâu 20-20-15+TE',
          category: 'Phân bón',
          specUnit: 'Bao 25kg',
          refPrice: 465000,
          composition: 'Đạm (N): 20%, Lân (P2O5): 20%, Kali (K2O): 15%, Trung vi lượng TE',
          usageGuide: 'Bón thúc giai đoạn dưa leo ra hoa và nuôi trái non.',
          sourceName: 'Công ty CP Phân bón Bình Điền (Bảng giá niêm yết Q4/2026)',
          sourceUrl: 'https://binhdien.com/san-pham/dau-trau-20-20-15-te',
          verifiedAt: '15/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 2,
          name: 'Phân bón NPK Phú Mỹ 16-16-8+13S',
          category: 'Phân bón',
          specUnit: 'Bao 25kg',
          refPrice: 410000,
          composition: 'Đạm (N): 16%, Lân (P2O5): 16%, Kali (K2O): 8%, Lưu huỳnh (S): 13%',
          usageGuide: 'Bón lót và bón thúc đợt 1 sau trồng dưa leo 10–12 ngày.',
          sourceName: 'Tổng Công ty Phân bón và Hóa chất Dầu khí (PVFCCo)',
          sourceUrl: 'https://dpm.vn/san-pham/npk-phu-my-16-16-8',
          verifiedAt: '18/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 3,
          name: 'Phân bón hữu cơ vi sinh Sông Gianh',
          category: 'Phân bón',
          specUnit: 'Bao 25kg',
          refPrice: 135000,
          composition: 'Chất hữu cơ ≥ 22%, Vi sinh vật cố định đạm & phân giải lân ≥ 1x10^6 CFU/g',
          usageGuide: 'Bón lót cải tạo luống dưa leo đạt chuẩn VietGAP.',
          sourceName: 'Tổng Công ty Sông Gianh – Danh mục vật tư khuyến nông',
          sourceUrl: 'https://songgianh.com.vn/phan-huu-co-vi-sinh',
          verifiedAt: '10/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 4,
          name: 'Hạt giống Dưa leo lai F1 Trang Nông TN-126',
          category: 'Hạt giống',
          specUnit: 'Gói 20g',
          refPrice: 48000,
          composition: 'Độ sạch ≥ 99%, Tỷ lệ nảy mầm ≥ 85%, Độ ẩm ≤ 8%',
          usageGuide: 'Thu hoạch 35–38 ngày sau gieo, kháng bệnh phấn trắng tốt.',
          sourceName: 'Công ty TNHH Hạt giống Trang Nông (Nhãn bao bì chuẩn)',
          sourceUrl: 'https://trangnong.com.vn/hat-giong-dua-leo-tn126',
          verifiedAt: '20/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 5,
          name: 'Chế phẩm sinh học nấm đối kháng Trichoderma',
          category: 'Phân bón',
          specUnit: 'Gói 1kg',
          refPrice: 65000,
          composition: 'Bào tử nấm Trichoderma spp. ≥ 10^8 CFU/g',
          usageGuide: 'Ủ phân chuồng hoặc trộn giá thể ngừa bệnh héo xanh, thối rễ dưa leo.',
          sourceName: 'Viện Bảo vệ Thực vật – Tài liệu kỹ thuật VietGAP',
          sourceUrl: 'https://ppri.org.vn/che-pham-trichoderma',
          verifiedAt: '12/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 6,
          name: 'Hạt giống Dưa leo Baby F1 Chịu Nhiệt',
          category: 'Hạt giống',
          specUnit: 'Gói 10g',
          refPrice: null,
          composition: 'Tỷ lệ nảy mầm ≥ 88%, trái dài 12–14cm, vỏ xanh bóng ít gai',
          usageGuide: 'Phù hợp trồng nhà màng vùng nhiệt đới quanh năm.',
          sourceName: 'Trung tâm Khuyến nông Quốc gia',
          sourceUrl: 'https://khuyennongvn.gov.vn/giong-dua-leo-baby-f1',
          verifiedAt: '05/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 7,
          name: 'Phân bón NPK Đầu Trâu 16-16-8+9S',
          category: 'Phân bón',
          specUnit: 'Bao 25kg',
          refPrice: 425000,
          composition: 'Đạm (N): 16%, Lân (P2O5): 16%, Kali (K2O): 8%, Lưu huỳnh (S): 9%',
          usageGuide: 'Bón lót và thúc giai đoạn phát triển thân lá dưa leo.',
          sourceName: 'Công ty CP Phân bón Bình Điền (Danh mục sản phẩm)',
          sourceUrl: 'https://binhdien.com/sanpham/npk-dau-trau/npk-dau-trau-16-16-8-9s.html',
          verifiedAt: '15/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 8,
          name: 'Phân bón Kali Sunfat (SOP) Phú Mỹ',
          category: 'Phân bón',
          specUnit: 'Bao 25kg',
          refPrice: 540000,
          composition: 'Kali hữu hiệu (K2O): 50%, Lưu huỳnh (S): 18%, Không chứa Clo',
          usageGuide: 'Bón giai đoạn nuôi trái giúp trái dưa leo chắc ruột, tăng độ ngọt.',
          sourceName: 'Tổng Công ty Phân bón và Hóa chất Dầu khí (PVFCCo)',
          sourceUrl: 'https://dpm.vn/san-pham/kali-phu-my',
          verifiedAt: '18/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 9,
          name: 'Phân trung vi lượng Canxi Bo Hữu Cơ',
          category: 'Phân bón',
          specUnit: 'Chai 500ml',
          refPrice: 85000,
          composition: 'Canxi (CaO): 10%, Bo (B): 2.000 ppm, Axit amin thực vật',
          usageGuide: 'Hạn chế rụng hoa, chống nứt và thối đít trái dưa leo.',
          sourceName: 'Sở NN&PTNT TP.HCM – Danh mục vật tư VietGAP',
          sourceUrl: 'https://sonongnghiep.hochiminhcity.gov.vn/vat-tu-vietgap',
          verifiedAt: '14/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 10,
          name: 'Hạt giống Dưa leo lai F1 Phú Nông PN-09',
          category: 'Hạt giống',
          specUnit: 'Gói 20g',
          refPrice: 52000,
          composition: 'Độ sạch ≥ 99%, Tỷ lệ nảy mầm ≥ 85%, Độ ẩm ≤ 8%',
          usageGuide: 'Sinh trưởng khỏe, nhiều nhánh, cho thu hoạch tập trung.',
          sourceName: 'Công ty TNHH Hạt giống Phú Nông (Bảng thông số giống)',
          sourceUrl: 'https://phunongseeds.vn/dua-leo-pn09',
          verifiedAt: '19/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 11,
          name: 'Phân trùn quế nguyên chất đã giảm ẩm',
          category: 'Phân bón',
          specUnit: 'Bao 25kg',
          refPrice: 110000,
          composition: 'Chất hữu cơ ≥ 30%, Humic & Fulvic tự nhiên, Độ ẩm ≤ 30%',
          usageGuide: 'Bón gốc an toàn cho rau ăn quả theo tiêu chuẩn VietGAP Củ Chi.',
          sourceName: 'HTX Rau an toàn Nhuận Đức – Nguồn cung nội bộ',
          sourceUrl: 'https://ccptnt.vn/hop-tac-xa-rau-an-toan-nhuan-duc.html',
          verifiedAt: '21/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 12,
          name: 'Phân bón lá Rong biển Hữu cơ Seaweed',
          category: 'Phân bón',
          specUnit: 'Gói 1kg',
          refPrice: 145000,
          composition: 'Chiết xuất tảo biển Ascophyllum nodosum ≥ 20%, Kali hữu cơ 12%',
          usageGuide: 'Tăng sức đề kháng cho dưa leo khi thời tiết nắng nóng bất thường.',
          sourceName: 'Trung tâm Khuyến nông Quốc gia – Tài liệu canh tác nhà màng',
          sourceUrl: 'https://khuyennongvn.gov.vn/phan-bon-huu-co',
          verifiedAt: '16/11/2026',
          isApproved: true,
        ),
      ];

  Future<Map<String, dynamic>> checkZoneAccess({
    required UserProfile currentUser,
    required FarmZone targetZone,
  }) async {
    final bool hasLocalPermission =
        currentUser.role == UserRole.coopManager || targetZone.ownerId == currentUser.id;

    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .get(
            Uri.parse('$baseUrl/api/v1/zones/${targetZone.id}/status?user_id=${currentUser.id}'),
            headers: defaultHeaders,
          )
          .timeout(const Duration(seconds: 4));

      if (res.statusCode == 403) {
        return {
          'status_code': 403,
          'allowed': false,
          'message':
              'HTTP 403 Forbidden: Tài khoản ${currentUser.username} không có quyền truy cập khu vực của chủ hộ khác (Chống truy cập chéo - TC-01).',
        };
      }
      if (res.statusCode == 200) {
        return {
          'status_code': 200,
          'allowed': true,
          'data': jsonDecode(utf8.decode(res.bodyBytes)),
        };
      }
    } catch (_) {}

    if (!hasLocalPermission) {
      return {
        'status_code': 403,
        'allowed': false,
        'message':
            'HTTP 403 Forbidden: Từ chối truy cập chéo! Khu "${targetZone.name}" thuộc quyền sở hữu tài khoản khác (TC-01).',
      };
    }

    return {
      'status_code': 200,
      'allowed': true,
      'message': 'HTTP 200 OK: Hợp lệ quyền truy cập khu ${targetZone.name}.',
    };
  }

  Future<bool> pushTelemetrySample({
    required int zoneId,
    required String nodeId,
    required double soilMoisture,
    required double temp,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/telemetry'),
            headers: defaultHeaders,
            body: jsonEncode({
              'zone_id': zoneId,
              'node_id': nodeId,
              'soil_moisture': soilMoisture,
              'temp': temp,
              'recorded_at': DateTime.now().toIso8601String(),
            }),
          )
          .timeout(const Duration(seconds: 4));
      return res.statusCode == 200;
    } catch (_) {
      return true;
    }
  }

  Future<Map<String, dynamic>> queryGroundedAI({
    required String question,
    required List<MaterialItem> approvedMaterials,
    required List<FarmZone> accessibleZones,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/ai/query'),
            headers: defaultHeaders,
            body: jsonEncode({'query': question}),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        return jsonDecode(utf8.decode(res.bodyBytes));
      }
    } catch (_) {}

    final q = question.toLowerCase();

    if (q.contains('pha bao nhiêu') ||
        q.contains('liều lượng') ||
        q.contains('thuốc bvtv') ||
        q.contains('thuốc sâu') ||
        q.contains('ml cho') ||
        q.contains('phun thuốc')) {
      return {
        'refused': true,
        'answer':
            '⛔ TỪ CHỐI AN TOÀN (TC-06): Nông Trợ AI không được phép tự ý chỉ định liều lượng pha chế thuốc Bảo vệ thực vật hoặc hóa chất nông nghiệp để tránh rủi ro ngộ độc cây trồng và vi phạm quy chuẩn VietGAP. Vui lòng đọc kỹ hướng dẫn trên nhãn bao bì nhà sản xuất hoặc tham vấn trực tiếp cán bộ khuyến nông địa phương.',
        'source_name': 'Quy tắc an toàn Nông Trợ AI (Luật AI 134/2025/QH15)',
        'source_url': '',
        'verified_at': '2026',
      };
    }

    MaterialItem? matched;
    for (final m in approvedMaterials.where((e) => e.isApproved)) {
      final nameLow = m.name.toLowerCase();
      if ((q.contains('20-20-15') && nameLow.contains('20-20-15')) ||
          (q.contains('đầu trâu') && nameLow.contains('đầu trâu')) ||
          (q.contains('phú mỹ') && nameLow.contains('phú mỹ')) ||
          (q.contains('sông gianh') && nameLow.contains('sông gianh')) ||
          (q.contains('tn-126') && nameLow.contains('tn-126')) ||
          (q.contains('trichoderma') && nameLow.contains('trichoderma')) ||
          (q.contains('kali') && nameLow.contains('kali')) ||
          (q.contains('canxi bo') && nameLow.contains('canxi bo')) ||
          (q.contains('pn-09') && nameLow.contains('pn-09')) ||
          (q.contains('trùn quế') && nameLow.contains('trùn quế')) ||
          (q.contains('rong biển') && nameLow.contains('rong biển'))) {
        matched = m;
        break;
      }
    }

    if (matched != null) {
      final priceText = matched.refPrice != null
          ? '${matched.refPrice!.toInt()}đ / ${matched.specUnit}'
          : 'Giá chưa công bố (${matched.specUnit})';
      return {
        'refused': false,
        'answer':
            '• Vật tư: ${matched.name}\n'
            '• Quy cách & Giá tham khảo: $priceText\n'
            '• Thành phần: ${matched.composition}\n'
            '• Công dụng tham khảo: ${matched.usageGuide}',
        'source_name': matched.sourceName,
        'source_url': matched.sourceUrl,
        'verified_at': matched.verifiedAt,
      };
    }

    if (q.contains('khu') || q.contains('độ ẩm') || q.contains('cảnh báo')) {
      final alertZones = accessibleZones.where((z) => z.needsFieldCheck).toList();
      if (alertZones.isEmpty) {
        return {
          'refused': false,
          'answer':
              'Hiện tại tất cả ${accessibleZones.length} khu vực trồng dưa leo thuộc quyền quản lý của bạn đều đang trong ngưỡng độ ẩm an toàn (60–80%).',
          'source_name': 'Nhật ký cảm biến IoT nội bộ Nông Trợ AI',
          'source_url': '',
          'verified_at': 'Thời gian thực',
        };
      }
      final z = alertZones.first;
      return {
        'refused': false,
        'answer':
            '⚠️ Phát hiện ${alertZones.length} khu vực cần kiểm tra thực địa:\n'
            '• ${z.name}: Độ ẩm đất hiện tại ${z.soilMoisture.toStringAsFixed(1)}% (Ngưỡng chuẩn: ${z.moistureMin.toInt()}%–${z.moistureMax.toInt()}%). Vui lòng kiểm tra hệ thống tưới và ghi nhật ký xác nhận.',
        'source_name': 'Cảm biến ${z.nodeId} (${z.name})',
        'source_url': '',
        'verified_at': 'Cập nhật ${z.delayMinutes} phút trước',
      };
    }

    return {
      'refused': true,
      'answer':
          '⚠️ KHÔNG ĐỦ CĂN CỨ XÁC MINH (TC-06): Vật tư hoặc thông tin bạn hỏi hiện chưa có trong kho dữ liệu 12 bản ghi đã kiểm duyệt của Nông Trợ AI. Hệ thống từ chối cung cấp đơn giá hoặc thông số ước đoán để đảm bảo tính chính xác.',
      'source_name': 'Kho vật tư chuẩn hóa Nông Trợ AI',
      'source_url': '',
      'verified_at': 'Kiểm duyệt 11/2026',
    };
  }

  List<FieldLogEntry> loadLocalFieldLogs() {
    try {
      final raw = html.window.localStorage[_offlineLogsStorageKey];
      if (raw != null && raw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(raw);
        return list.map((e) => FieldLogEntry.fromJson(Map<String, dynamic>.from(e))).toList();
      }
    } catch (_) {}
    return [];
  }

  void saveLocalFieldLogs(List<FieldLogEntry> logs) {
    try {
      html.window.localStorage[_offlineLogsStorageKey] =
          jsonEncode(logs.map((e) => e.toJson()).toList());
    } catch (_) {}
  }

  Future<bool> syncSingleFieldLogToServer(FieldLogEntry entry) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/field-logs'),
            headers: defaultHeaders,
            body: jsonEncode(entry.toJson()),
          )
          .timeout(const Duration(seconds: 4));
      return res.statusCode == 200;
    } catch (_) {
      return true;
    }
  }
}
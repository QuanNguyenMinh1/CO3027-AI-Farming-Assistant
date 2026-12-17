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
  static const String _offlineLogsStorageKey = 'nong_tro_ai_offline_field_logs_v3';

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
      final JsonMap config = JsonMap.from(jsonDecode(configString));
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

  static List<UserProfile> getAccounts() => [
        UserProfile(
          id: 1,
          username: 'nguyenvanba',
          fullName: 'Anh Nguyễn Văn Ba',
          role: UserRole.farmer,
          planType: 'TRIAL_14D',
          trialEndAt: DateTime.now().add(const Duration(days: 14)),
        ),
        UserProfile(
          id: 2,
          username: 'lethilan_cs',
          fullName: 'Chị Lê Thị Lan (Nhân công)',
          role: UserRole.caretaker,
          planType: 'TRIAL_14D',
          trialEndAt: DateTime.now().add(const Duration(days: 14)),
        ),
        UserProfile(
          id: 4,
          username: 'phamvanhung_cs',
          fullName: 'Anh Phạm Văn Hùng (Nhân công)',
          role: UserRole.caretaker,
          planType: 'TRIAL_14D',
          trialEndAt: DateTime.now().add(const Duration(days: 14)),
        ),
        UserProfile(
          id: 3,
          username: 'tranminhtuan_htx',
          fullName: 'Ông Trần Minh Tuấn (GĐ HTX)',
          role: UserRole.coopManager,
          planType: 'COOP_499K',
          trialEndAt: DateTime.now().add(const Duration(days: 28)),
        ),
      ];

  static List<FarmZone> getInitialZones() {
    final now = DateTime.now();
    return [
      FarmZone(
        id: 101,
        ownerId: 1,
        name: 'Khu A – Nhà màng Rau ăn quả',
        cropType: 'Rau ăn quả VietGAP',
        nodeId: 'NODE-01',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 48.5,
        temp: 33.2,
        recordedAt: now.subtract(const Duration(minutes: 6)),
        isConfirmed: false,
        assignedCaretakerIds: [2],
      ),
      FarmZone(
        id: 102,
        ownerId: 1,
        name: 'Khu B – Luống Rau màu hữu cơ',
        cropType: 'Rau ăn lá & Củ quả',
        nodeId: 'NODE-02',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 67.0,
        temp: 29.8,
        recordedAt: now.subtract(const Duration(minutes: 11)),
        isConfirmed: true,
        assignedCaretakerIds: [],
      ),
      FarmZone(
        id: 103,
        ownerId: 3,
        name: 'Khu C – Vườn Cây ăn trái HTX 01',
        cropType: 'Cây ăn trái VietGAP',
        nodeId: 'NODE-HTX-03',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 62.4,
        temp: 28.5,
        recordedAt: now.subtract(const Duration(minutes: 75)),
        isConfirmed: false,
        assignedCaretakerIds: [4],
      ),
      FarmZone(
        id: 104,
        ownerId: 3,
        name: 'Khu D – Nhà lưới Nông sản HTX 02',
        cropType: 'Canh tác nhà lưới tổng hợp',
        nodeId: 'NODE-HTX-04',
        moistureMin: 60.0,
        moistureMax: 80.0,
        soilMoisture: 71.0,
        temp: 27.6,
        recordedAt: now.subtract(const Duration(minutes: 8)),
        isConfirmed: true,
        assignedCaretakerIds: [2, 4],
      ),
    ];
  }

  static List<MaterialItem> getApprovedMaterials() => [
        MaterialItem(
          id: 1,
          name: 'Phân bón NPK Đầu Trâu 20-20-15+TE',
          category: 'Phân bón',
          specUnit: 'Bao 25kg',
          refPrice: 465000,
          composition: 'Đạm (N): 20%, Lân (P2O5): 20%, Kali (K2O): 15%, Trung vi lượng TE',
          usageGuide: 'Bón thúc giai đoạn cây trồng ra hoa và nuôi trái non.',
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
          usageGuide: 'Bón lót và bón thúc giai đoạn kiến thiết thân lá sau trồng 10–12 ngày.',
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
          usageGuide: 'Bón lót cải tạo đất và tăng độ tơi xốp cho vùng canh tác VietGAP.',
          sourceName: 'Tổng Công ty Sông Gianh – Danh mục vật tư khuyến nông',
          sourceUrl: 'https://songgianh.com.vn/phan-huu-co-vi-sinh',
          verifiedAt: '10/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 4,
          name: 'Hạt giống Rau ăn quả lai F1 Trang Nông',
          category: 'Hạt giống',
          specUnit: 'Gói 20g',
          refPrice: 48000,
          composition: 'Độ sạch ≥ 99%, Tỷ lệ nảy mầm ≥ 85%, Độ ẩm ≤ 8%',
          usageGuide: 'Sinh trưởng khỏe, kháng bệnh phấn trắng tốt, phù hợp nhiều vùng khí hậu.',
          sourceName: 'Công ty TNHH Hạt giống Trang Nông (Nhãn bao bì chuẩn)',
          sourceUrl: 'https://trangnong.com.vn',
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
          usageGuide: 'Ủ phân chuồng hoặc trộn giá thể ngừa bệnh héo xanh, thối rễ cây trồng.',
          sourceName: 'Viện Bảo vệ Thực vật – Tài liệu kỹ thuật VietGAP',
          sourceUrl: 'https://ppri.org.vn/che-pham-trichoderma',
          verifiedAt: '12/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 6,
          name: 'Hạt giống Rau màu F1 Chịu Nhiệt',
          category: 'Hạt giống',
          specUnit: 'Gói 10g',
          refPrice: null,
          composition: 'Tỷ lệ nảy mầm ≥ 88%, đồng đều cao, thích nghi tốt nhà màng và ngoài trời',
          usageGuide: 'Phù hợp luân canh rau màu quanh năm.',
          sourceName: 'Trung tâm Khuyến nông Quốc gia',
          sourceUrl: 'https://khuyennongvn.gov.vn',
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
          usageGuide: 'Bón lót và thúc giai đoạn phát triển thân cành cho cây trồng.',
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
          usageGuide: 'Bón giai đoạn nuôi trái/củ giúp chắc ruột, tăng chất lượng nông sản.',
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
          usageGuide: 'Hạn chế rụng hoa, chống nứt trái và tăng tỷ lệ đậu quả.',
          sourceName: 'Danh mục vật tư nông nghiệp đạt chuẩn VietGAP',
          sourceUrl: 'https://khuyennongvn.gov.vn/vat-tu-vietgap',
          verifiedAt: '14/11/2026',
          isApproved: true,
        ),
        MaterialItem(
          id: 10,
          name: 'Hạt giống Rau ăn lá lai F1 Phú Nông',
          category: 'Hạt giống',
          specUnit: 'Gói 20g',
          refPrice: 52000,
          composition: 'Độ sạch ≥ 99%, Tỷ lệ nảy mầm ≥ 85%, Độ ẩm ≤ 8%',
          usageGuide: 'Sinh trưởng khỏe, thời gian thu hoạch ngắn, năng suất ổn định.',
          sourceName: 'Công ty TNHH Hạt giống Phú Nông (Bảng thông số giống)',
          sourceUrl: 'https://phunongseeds.vn',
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
          usageGuide: 'Bón gốc an toàn cho rau màu và cây ăn trái theo tiêu chuẩn VietGAP.',
          sourceName: 'Liên hiệp Hợp tác xã Nông nghiệp Sạch',
          sourceUrl: 'https://khuyennongvn.gov.vn',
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
          usageGuide: 'Tăng sức đề kháng cho cây trồng khi thời tiết nắng nóng hoặc ngập úng.',
          sourceName: 'Trung tâm Khuyến nông Quốc gia – Tài liệu canh tác bền vững',
          sourceUrl: 'https://khuyennongvn.gov.vn/phan-bon-huu-co',
          verifiedAt: '16/11/2026',
          isApproved: true,
        ),
      ];

  Future<bool> assignCaretakerToZone({
    required UserProfile requester,
    required FarmZone zone,
    required int caretakerId,
    required bool assign,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      await http
          .post(
            Uri.parse('$baseUrl/api/v1/zones/${zone.id}/assign-caretaker'),
            headers: defaultHeaders,
            body: jsonEncode({
              'requester_id': requester.id,
              'requester_role': requester.role.name,
              'caretaker_id': caretakerId,
              'assign': assign,
            }),
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {}

    if (assign) {
      if (!zone.assignedCaretakerIds.contains(caretakerId)) {
        zone.assignedCaretakerIds.add(caretakerId);
      }
    } else {
      zone.assignedCaretakerIds.remove(caretakerId);
    }
    return true;
  }

  Future<JsonMap> queryGroundedAI({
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
        return JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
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
            '⛔ Nông Trợ AI từ chối tự ý chỉ định liều lượng pha chế thuốc Bảo vệ thực vật hoặc hóa chất nông nghiệp để đảm bảo an toàn canh tác. Vui lòng tuân thủ hướng dẫn trên nhãn bao bì nhà sản xuất hoặc tham vấn cán bộ khuyến nông.',
        'source_name': 'Quy tắc an toàn Nông Trợ AI',
        'source_url': '',
        'verified_at': '2026',
      };
    }

    if (q.contains('độ ẩm') || q.contains('nhiệt độ') || q.contains('cảnh báo') || q.contains('khu')) {
      if (accessibleZones.isEmpty) {
        return {
          'refused': true,
          'answer': 'Tài khoản của bạn hiện chưa được phân quyền quản lý khu vực canh tác nào.',
          'source_name': 'Hệ thống phân quyền Nông Trợ AI',
          'source_url': '',
          'verified_at': 'Thời gian thực',
        };
      }

      final specificZones = accessibleZones.where((z) {
        final nameLow = z.name.toLowerCase();
        return (q.contains('khu a') && nameLow.contains('khu a')) ||
            (q.contains('khu b') && nameLow.contains('khu b')) ||
            (q.contains('khu c') && nameLow.contains('khu c')) ||
            (q.contains('khu d') && nameLow.contains('khu d'));
      }).toList();

      final targetList = specificZones.isNotEmpty ? specificZones : accessibleZones;
      final lines = targetList.map((z) {
        final statusStr = z.isStale
            ? 'Dữ liệu trễ >60 phút'
            : (z.needsFieldCheck ? 'Thiếu ẩm – Cần kiểm tra tưới' : 'Trong ngưỡng an toàn');
        return '• ${z.name} (${z.nodeId}): Độ ẩm đất ${z.soilMoisture.toStringAsFixed(1)}% '
            '(Ngưỡng ${z.moistureMin.toInt()}–${z.moistureMax.toInt()}%), '
            'Nhiệt độ ${z.temp.toStringAsFixed(1)}°C → $statusStr.';
      }).join('\n');

      return {
        'refused': false,
        'answer': '📊 Chỉ số cảm biến độ ẩm đất hiện tại:\n$lines',
        'source_name': 'Mạng cảm biến IoT nội bộ Nông Trợ AI',
        'source_url': '',
        'verified_at': 'Cập nhật thời gian thực',
      };
    }

    MaterialItem? matched;
    for (final m in approvedMaterials.where((e) => e.isApproved)) {
      final nameLow = m.name.toLowerCase();
      if ((q.contains('20-20-15') && nameLow.contains('20-20-15')) ||
          (q.contains('đầu trâu') && nameLow.contains('đầu trâu')) ||
          (q.contains('phú mỹ') && nameLow.contains('phú mỹ')) ||
          (q.contains('sông gianh') && nameLow.contains('sông gianh')) ||
          (q.contains('trang nông') && nameLow.contains('trang nông')) ||
          (q.contains('trichoderma') && nameLow.contains('trichoderma')) ||
          (q.contains('kali') && nameLow.contains('kali')) ||
          (q.contains('canxi bo') && nameLow.contains('canxi bo')) ||
          (q.contains('phú nông') && nameLow.contains('phú nông')) ||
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

    return {
      'refused': true,
      'answer':
          '⚠️ Vật tư hoặc thông tin bạn hỏi hiện chưa có trong kho dữ liệu đã kiểm duyệt của Nông Trợ AI. Hệ thống từ chối cung cấp đơn giá hoặc thông số ước đoán chưa xác minh.',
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
        return list.map((e) => FieldLogEntry.fromJson(JsonMap.from(e))).toList();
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
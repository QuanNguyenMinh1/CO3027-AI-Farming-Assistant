
// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import '../models/nong_tro_models.dart';

class NongTroService {
  static String? _cachedBaseUrl;
  static const String _offlineLogsStorageKey = 'nong_tro_ai_offline_field_logs_v3';
  static const String _tokenStorageKey = 'nong_tro_ai_access_token_v1';
  static final NumberFormat _vndFmt = NumberFormat('#,###', 'vi_VN');

  static const Set<String> _genericMaterialWords = {
    'phan', 'phân', 'bon', 'bón', 'gia', 'giá', 'quy', 'cach', 'cách',
    'bao', 'nhieu', 'nhiêu', 'loai', 'loại', 'hat', 'hạt', 'giong', 'giống',
    'huu', 'hữu', 'co', 'cơ', 'cay', 'cây', 'trong', 'trồng', 'cho', 'cua',
    'của', 'voi', 'với', 'nao', 'nào', 'duoc', 'được', 'can', 'cần', 'mua',
    'goi', 'gói', 'chai', 'nha', 'nhà', 'cong', 'công', 'dung', 'dụng',
    'thanh', 'thành', 'tham', 'khao', 'khảo', 'thuoc', 'thuốc',
  };

  static const Map<String, String> defaultHeaders = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'ngrok-skip-browser-warning': 'true',
    'bypass-tunnel-reminder': 'true',
  };

  // static Future<String> getBaseUrl() async {
  //   if (_cachedBaseUrl != null) return _cachedBaseUrl!;
  //   try {
  //     final configString = await rootBundle.loadString('assets/config.json');
  //     final JsonMap config = JsonMap.from(jsonDecode(configString));
  //     final url = (config['BACKEND_URL'] ?? config['server_url'] ?? '').toString();
  //     if (url.isNotEmpty) {
  //       _cachedBaseUrl = url.replaceAll(RegExp(r'/$'), '');
  //       return _cachedBaseUrl!;
  //     }
  //   } catch (e) {
  //     if (kDebugMode) debugPrint('Dùng URL mặc định local: $e');
  //   }
  //   _cachedBaseUrl = 'http://127.0.0.1:8000';
  //   return _cachedBaseUrl!;
  // }
  
  static Future<String> getBaseUrl() async {
    if (_cachedBaseUrl != null) return _cachedBaseUrl!;

    // 1. Khi mở web trực tiếp từ backend (port 8000): luôn dùng đúng origin đang mở
    //    (localhost:8000 hoặc 127.0.0.1:8000...) để khỏi dính CORS và tránh config.json cũ ghi đè.
    if (kIsWeb && Uri.base.port == 8000) {
      _cachedBaseUrl = Uri.base.origin;
      return _cachedBaseUrl!;
    }

    // 2. Đọc URL từ assets/config.json (khi chạy qua ngrok/domain riêng hoặc flutter run)
    try {
      final configString = await rootBundle.loadString('assets/config.json');
      final JsonMap config = JsonMap.from(jsonDecode(configString));
      final url = (config['BACKEND_URL'] ?? config['server_url'] ?? '').toString().trim();
      if (url.isNotEmpty) {
        _cachedBaseUrl = url.replaceAll(RegExp(r'/$'), '');
        return _cachedBaseUrl!;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Dùng URL mặc định local: $e');
    }

    // 3. Fallback local: khớp hostname khi chạy web (vd: localhost:60052 -> localhost:8000)
    if (kIsWeb && (Uri.base.host == 'localhost' || Uri.base.host == '127.0.0.1')) {
      _cachedBaseUrl = 'http://${Uri.base.host}:8000';
    } else {
      _cachedBaseUrl = 'http://127.0.0.1:8000';
    }
    return _cachedBaseUrl!;
  }

  static String formatVnd(double amount) => '${_vndFmt.format(amount.round())}đ';

  String? getAccessToken() {
    try {
      final raw = html.window.localStorage[_tokenStorageKey];
      return (raw != null && raw.isNotEmpty) ? raw : null;
    } catch (_) {
      return null;
    }
  }

  void saveAccessToken(String? token) {
    try {
      if (token == null || token.isEmpty) {
        html.window.localStorage.remove(_tokenStorageKey);
      } else {
        html.window.localStorage[_tokenStorageKey] = token;
      }
    } catch (_) {}
  }

  Map<String, String> _authHeaders() {
    final token = getAccessToken();
    if (token == null) return defaultHeaders;
    return {...defaultHeaders, 'Authorization': 'Bearer $token'};
  }

  String _extractError(http.Response res, String fallback) {
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is Map && body['detail'] != null) {
        return body['detail'].toString();
      }
    } catch (_) {}
    return fallback;
  }

  Future<({UserProfile? user, String? error})> registerAccount({
    required String username,
    required String fullName,
    required String phone,
    required String password,
    required UserRole role,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/auth/register'),
            headers: defaultHeaders,
            body: jsonEncode({
              'username': username.trim(),
              'full_name': fullName.trim(),
              'phone': phone.trim().isEmpty ? null : phone.trim(),
              'password': password,
              'role': role.name,
            }),
          )
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final data = JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
        saveAccessToken(data['access_token']?.toString());
        return (user: UserProfile.fromJson(JsonMap.from(data['user'])), error: null);
      }
      return (user: null, error: _extractError(res, 'Không thể đăng ký lúc này. Vui lòng thử lại.'));
    } catch (_) {
      return (user: null, error: 'Không kết nối được máy chủ. Vui lòng kiểm tra mạng.');
    }
  }

  Future<({UserProfile? user, String? error})> loginAccount({
    required String username,
    required String password,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/auth/login'),
            headers: defaultHeaders,
            body: jsonEncode({
              'username': username.trim(),
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final data = JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
        saveAccessToken(data['access_token']?.toString());
        return (user: UserProfile.fromJson(JsonMap.from(data['user'])), error: null);
      }
      return (user: null, error: _extractError(res, 'Tên đăng nhập hoặc mật khẩu chưa đúng.'));
    } catch (_) {
      return (user: null, error: 'Không kết nối được máy chủ. Vui lòng kiểm tra mạng.');
    }
  }

  void logout() => saveAccessToken(null);

  Future<UserProfile?> fetchCurrentUser() async {
    if (getAccessToken() == null) return null;
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .get(Uri.parse('$baseUrl/api/v1/auth/me'), headers: _authHeaders())
          .timeout(const Duration(seconds: 6));
      // if (res.statusCode == 200) {
      //   return UserProfile.fromJson(JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes))));
      // }
      if (res.statusCode == 200) {
        final decoded = JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
        final userJson = decoded['user'] is Map
            ? JsonMap.from(decoded['user'] as Map)
            : decoded;
        return UserProfile.fromJson(userJson);
      }
      if (res.statusCode == 401) {
        saveAccessToken(null);
      }
    } catch (_) {}
    return null;
  }

  Future<List<UserProfile>> fetchCaretakers() async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .get(Uri.parse('$baseUrl/api/v1/caretakers'), headers: _authHeaders())
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final List<dynamic> list = jsonDecode(utf8.decode(res.bodyBytes));
        return list.map((e) => UserProfile.fromJson(JsonMap.from(e))).toList();
      }
    } catch (_) {}
    return [];
  }

  Future<({List<FarmZone> zones, bool ok})> fetchZones() async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .get(Uri.parse('$baseUrl/api/v1/zones'), headers: _authHeaders())
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final List<dynamic> list = jsonDecode(utf8.decode(res.bodyBytes));
        return (
          zones: list.map((e) => FarmZone.fromJson(JsonMap.from(e))).toList(),
          ok: true,
        );
      }
    } catch (_) {}
    return (zones: <FarmZone>[], ok: false);
  }

  Future<({FarmZone? zone, String? error})> createZone({
    required String name,
    required String cropType,
    required String nodeId,
    double moistureMin = 60.0,
    double moistureMax = 80.0,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/zones'),
            headers: _authHeaders(),
            body: jsonEncode({
              'name': name.trim(),
              'crop_type': cropType.trim(),
              'node_id': nodeId.trim(),
              'moisture_min': moistureMin,
              'moisture_max': moistureMax,
            }),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        return (
          zone: FarmZone.fromJson(JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)))),
          error: null,
        );
      }
      return (zone: null, error: _extractError(res, 'Không thể tạo khu vườn.'));
    } catch (_) {
      return (zone: null, error: 'Chưa kết nối được máy chủ.');
    }
  }

  Future<String?> assignCaretakerToZone({
    required UserProfile requester,
    required FarmZone zone,
    required int caretakerId,
    required bool assign,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/zones/${zone.id}/assign-caretaker'),
            headers: _authHeaders(),
            body: jsonEncode({
              'requester_id': requester.id,
              'requester_role': requester.role.name,
              'caretaker_id': caretakerId,
              'assign': assign,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        if (assign) {
          if (!zone.assignedCaretakerIds.contains(caretakerId)) {
            zone.assignedCaretakerIds.add(caretakerId);
          }
        } else {
          zone.assignedCaretakerIds.remove(caretakerId);
        }
        return null;
      }
      return _extractError(res, 'Không thể cập nhật phân công lúc này.');
    } catch (_) {
      return 'Chưa kết nối được máy chủ. Vui lòng kiểm tra mạng.';
    }
  }

  Future<({String? paymentUrl, String? txnRef, String? error})> createVnpayPayment(String planCode) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/billing/vnpay/create'),
            headers: _authHeaders(),
            body: jsonEncode({'plan_code': planCode}),
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final data = JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
        return (
          paymentUrl: data['payment_url']?.toString(),
          txnRef: (data['txn_ref'] ?? data['vnp_txn_ref'])?.toString(),
          error: null,
        );
      }
      return (
        paymentUrl: null,
        txnRef: null,
        error: _extractError(res, 'Không khởi tạo được thanh toán VNPAY.'),
      );
    } catch (_) {
      return (
        paymentUrl: null,
        txnRef: null,
        error: 'Chưa kết nối được máy chủ thanh toán. Vui lòng thử lại.',
      );
    }
  }

  Future<JsonMap?> verifyVnpayReturn(Map<String, String> queryParams) async {
    try {
      final baseUrl = await getBaseUrl();
      final uri = Uri.parse('$baseUrl/api/v1/vnpay/return').replace(
        queryParameters: queryParams,
      );
      final res = await http.get(uri, headers: defaultHeaders).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        return JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
      }
    } catch (_) {}
    return null;
  }

  Future<List<SubscriptionTx>> fetchPaymentHistory() async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .get(Uri.parse('$baseUrl/api/v1/billing/transactions'), headers: _authHeaders())
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final List<dynamic> list = jsonDecode(utf8.decode(res.bodyBytes));
        return list.map((e) => SubscriptionTx.fromJson(JsonMap.from(e))).toList();
      }
    } catch (_) {}
    return [];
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

  Future<JsonMap> queryGroundedAI({
    required UserProfile currentUser,
    required String question,
    required List<MaterialItem> approvedMaterials,
    required List<FarmZone> accessibleZones,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/ai/query'),
            headers: _authHeaders(),
            body: jsonEncode({
              'query': question,
              'user_id': currentUser.id,
              'role': currentUser.role.name,
            }),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        return JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
      }
    } catch (_) {}

    final q = question.toLowerCase().trim();

    if (q.contains('pha bao nhiêu') ||
        q.contains('liều lượng') ||
        q.contains('thuốc bvtv') ||
        q.contains('thuốc sâu') ||
        q.contains('ml cho') ||
        q.contains('phun thuốc')) {
      return {
        'refused': true,
        'answer':
            'Trợ lý không tự ý chỉ định liều lượng pha thuốc bảo vệ thực vật để đảm bảo an toàn canh tác. Vui lòng làm theo nhãn bao bì nhà sản xuất hoặc hỏi cán bộ khuyến nông.',
        'source_name': 'Quy tắc an toàn Nông Trợ AI',
        'source_url': '',
        'verified_at': '2026',
      };
    }

    if (q.contains('độ ẩm') ||
        q.contains('nhiệt độ') ||
        q.contains('cảnh báo') ||
        q.contains('tưới') ||
        q.contains('khu') ||
        q.contains('tình trạng vườn')) {
      if (accessibleZones.isEmpty) {
        return {
          'refused': true,
          'answer': 'Tài khoản của bạn hiện chưa có khu vườn nào.',
          'source_name': 'Thông tin khu vườn Nông Trợ AI',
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
        final String statusStr;
        if (z.isStale) {
          statusStr = 'Số liệu chưa cập nhật';
        } else if (z.needsFieldCheck) {
          statusStr = z.isTooDry
              ? 'Thiếu ẩm – cần tưới kiểm tra'
              : 'Ẩm cao – cần kiểm tra thoát nước';
        } else if (z.isOutOfThreshold && z.isConfirmed) {
          statusStr = 'Đã kiểm tra hiện trường';
        } else {
          statusStr = 'Ổn định';
        }
        return '• ${z.name}: Độ ẩm đất ${z.soilMoisture.toStringAsFixed(1)}% '
            '(mức phù hợp ${z.moistureMin.toInt()}–${z.moistureMax.toInt()}%), '
            'nhiệt độ ${z.temp.toStringAsFixed(1)}°C → $statusStr.';
      }).join('\n');

      return {
        'refused': false,
        'answer': 'Tình trạng độ ẩm đất hiện tại:\n$lines',
        'source_name': 'Thiết bị đo tại vườn Nông Trợ AI',
        'source_url': '',
        'verified_at': 'Cập nhật gần nhất',
      };
    }

    final queryTokens = q
        .replaceAll(RegExp(r'[^\p{L}\p{N}\-]+', unicode: true), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2 && !_genericMaterialWords.contains(t))
        .toList();

    MaterialItem? bestMatch;
    int bestScore = 0;

    for (final m in approvedMaterials.where((e) => e.isApproved)) {
      final nameLow = m.name.toLowerCase();
      int score = 0;
      for (final token in queryTokens) {
        if (nameLow.contains(token)) {
          score += RegExp(r'\d').hasMatch(token) ? 3 : 1;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        bestMatch = m;
      }
    }

    if (bestMatch != null && bestScore >= 2) {
      final priceText = bestMatch.refPrice != null
          ? '${formatVnd(bestMatch.refPrice!)} / ${bestMatch.specUnit}'
          : 'Giá chưa công bố (${bestMatch.specUnit})';
      return {
        'refused': false,
        'answer':
            '• Vật tư: ${bestMatch.name}\n'
            '• Quy cách & Giá tham khảo: $priceText\n'
            '• Thành phần: ${bestMatch.composition}\n'
            '• Công dụng tham khảo: ${bestMatch.usageGuide}',
        'source_name': bestMatch.sourceName,
        'source_url': bestMatch.sourceUrl,
        'verified_at': bestMatch.verifiedAt,
      };
    }

    return {
      'refused': true,
      'answer':
          'Thông tin bạn hỏi hiện chưa có trong kho vật tư đã kiểm duyệt của Nông Trợ AI. Hệ thống không đưa ra giá hoặc thông số ước đoán chưa xác minh.',
      'source_name': 'Kho vật tư đã xác minh Nông Trợ AI',
      'source_url': '',
      'verified_at': '11/2026',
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
            headers: _authHeaders(),
            body: jsonEncode(entry.toJson()),
          )
          .timeout(const Duration(seconds: 5));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}

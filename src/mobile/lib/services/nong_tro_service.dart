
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

  Future<List<MaterialItem>> fetchSupplies({String? query, String? category}) async {
    final baseUrl = await getBaseUrl();
    final params = <String, String>{};
    if (query != null && query.trim().isNotEmpty) {
      params['q'] = query.trim();
    }
    if (category != null && category.trim().isNotEmpty) {
      params['category'] = category.trim();
    }
    final uri = Uri.parse('$baseUrl/api/v1/supplies')
        .replace(queryParameters: params.isEmpty ? null : params);

    final resp = await http
        .get(uri, headers: _authHeaders())
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) {
      throw Exception('Không tải được danh mục vật tư (${resp.statusCode})');
    }
    final List<dynamic> data = jsonDecode(utf8.decode(resp.bodyBytes));
    return data
        .map((e) => MaterialItem.fromJson(JsonMap.from(e)))
        .toList();
  }

  Future<JsonMap> crawlSuppliesNow({int? limit}) async {
    final baseUrl = await getBaseUrl();
    final uri = Uri.parse('$baseUrl/api/v1/supplies/crawl').replace(
      queryParameters: limit == null ? null : {'limit': '$limit'},
    );
    final resp = await http
        .post(uri, headers: _authHeaders())
        .timeout(const Duration(seconds: 180));
    if (resp.statusCode != 200) {
      throw Exception('Đồng bộ giá thất bại (${resp.statusCode})');
    }
    return JsonMap.from(jsonDecode(utf8.decode(resp.bodyBytes)));
  }

  String _extractApiError(http.Response res, String fallback) {
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is Map && body['detail'] != null) {
        return body['detail'].toString();
      }
    } catch (_) {}
    return '$fallback (${res.statusCode})';
  }

  Future<({bool? demoMode, String? error})> toggleDemoMode({
    required bool enabled,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/zones/demo-mode'),
            headers: _authHeaders(),
            body: jsonEncode({'enabled': enabled}),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes)));
        return (demoMode: data['demo_mode'] == true, error: null);
      }
      return (
        demoMode: null,
        error: _extractApiError(res, 'Không thể đổi chế độ dữ liệu mẫu'),
      );
    } catch (e) {
      return (demoMode: null, error: 'Lỗi kết nối máy chủ: $e');
    }
  }

  Future<String?> recordManualReading({
    required int zoneId,
    required double soilMoisture,
    double? temp,
    String note = '',
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final payload = <String, dynamic>{
        'soil_moisture': soilMoisture,
        'note': note.trim(),
      };
      if (temp != null) payload['temp'] = temp;
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/zones/$zoneId/manual-reading'),
            headers: _authHeaders(),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) return null;
      return _extractApiError(res, 'Không lưu được số đo nhập tay');
    } catch (e) {
      return 'Lỗi kết nối máy chủ: $e';
    }
  }

  Future<({JsonMap? data, String? error})> pairDeviceToken({
    required int zoneId,
    String? nodeId,
  }) async {
    try {
      final baseUrl = await getBaseUrl();
      final body = <String, dynamic>{};
      if (nodeId != null && nodeId.trim().isNotEmpty) {
        body['node_id'] = nodeId.trim().toUpperCase();
      }
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/v1/zones/$zoneId/device-token'),
            headers: _authHeaders(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        return (
          data: JsonMap.from(jsonDecode(utf8.decode(res.bodyBytes))),
          error: null,
        );
      }
      return (
        data: null,
        error: _extractApiError(res, 'Không thể cấp token thiết bị'),
      );
    } catch (e) {
      return (data: null, error: 'Lỗi kết nối máy chủ: $e');
    }
  }

  Future<String?> unpairDeviceToken({required int zoneId}) async {
    try {
      final baseUrl = await getBaseUrl();
      final res = await http
          .delete(
            Uri.parse('$baseUrl/api/v1/zones/$zoneId/device-token'),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) return null;
      return _extractApiError(res, 'Không thể hủy ghép nối thiết bị');
    } catch (e) {
      return 'Lỗi kết nối máy chủ: $e';
    }
  }
}

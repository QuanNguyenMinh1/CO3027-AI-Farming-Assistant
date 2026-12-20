typedef JsonMap = Map<String, dynamic>;
typedef StringList = List<String>;

enum UserRole {
  farmer,
  caretaker,
  coopManager,
}

UserRole _parseUserRole(dynamic raw) {
  final value = (raw ?? '').toString().trim().toLowerCase();
  if (value == 'caretaker') return UserRole.caretaker;
  if (value == 'coopmanager' || value == 'coop_manager') {
    return UserRole.coopManager;
  }
  return UserRole.farmer;
}

class UserProfile {
  final int id;
  final String username;
  final String fullName;
  final String phone;
  final UserRole role;
  String planType;
  DateTime trialEndAt;
  bool demoMode;

  UserProfile({
    required this.id,
    required this.username,
    required this.fullName,
    this.phone = '',
    required this.role,
    required this.planType,
    required this.trialEndAt,
    this.demoMode = false,
  });

  String get roleLabel {
    switch (role) {
      case UserRole.farmer:
        return 'Chủ nông hộ';
      case UserRole.caretaker:
        return 'Nhân công chăm sóc';
      case UserRole.coopManager:
        return 'Quản lý Hợp tác xã';
    }
  }

  String shortRoleLabel(bool isMobile) {
    switch (role) {
      case UserRole.farmer:
        return 'Chủ hộ';
      case UserRole.caretaker:
        return isMobile ? 'Nhân công' : 'Chăm sóc';
      case UserRole.coopManager:
        return isMobile ? 'HTX' : 'Quản lý HTX';
    }
  }

  int get maxZones {
    if (planType == 'COOP_499K' || role == UserRole.coopManager) return 6;
    return 2;
  }

  String get planDisplayName {
    switch (planType) {
      case 'FARMER_99K':
        return 'Gói Nông hộ (99.000đ/tháng • Tối đa 2 khu)';
      case 'PROMO_79K':
        return 'Gói Ưu đãi Nông hộ (79.000đ/tháng • Tối đa 2 khu)';
      case 'COOP_499K':
        return 'Gói Hợp tác xã (499.000đ/tháng • Tối đa 6 khu)';
      default:
        return 'Gói Dùng thử 14 ngày (0đ)';
    }
  }

  factory UserProfile.fromJson(JsonMap json) {
    final rawId = json['id'];
    final rawEnd = (json['plan_end_at'] ??
          json['planEndAt'] ??
          json['trial_end_at'] ??
          json['trialEndAt'])
      ?.toString() ??
      '';


    return UserProfile(
      id: rawId is int ? rawId : (int.tryParse(rawId?.toString() ?? '') ?? 0),
      username: json['username']?.toString() ?? '',
      fullName: (json['full_name'] ?? json['fullName'] ?? '').toString(),
      phone: json['phone']?.toString() ?? '',
      role: _parseUserRole(json['role']),
      planType: (json['plan_type'] ?? json['planType'] ?? 'TRIAL_14D').toString(),
      trialEndAt: DateTime.tryParse(rawEnd)?.toLocal() ??
        DateTime.now().add(const Duration(days: 14)),
      demoMode: json['demo_mode'] == true,
    );
  }
}

class FarmZone {
  final int id;
  final int ownerId;
  final String name;
  final String cropType;
  final String nodeId;
  final double moistureMin;
  final double moistureMax;
  double soilMoisture;
  double temp;
  DateTime recordedAt;
  bool hasRecordedAt;
  String sourceType; // none | iot_device | simulator | manual_input
  String sourceLabel;
  int? batteryPct;
  bool isDevicePaired;
  String? deviceTokenPrefix;
  DateTime? devicePairedAt;
  bool isConfirmed;
  List<int> assignedCaretakerIds;

  FarmZone({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.cropType,
    required this.nodeId,
    required this.moistureMin,
    required this.moistureMax,
    required this.soilMoisture,
    required this.temp,
    required this.recordedAt,
    this.hasRecordedAt = true,
    this.sourceType = 'none',
    this.sourceLabel = 'Chưa gắn cảm biến',
    this.batteryPct,
    this.isDevicePaired = false,
    this.deviceTokenPrefix,
    this.devicePairedAt,
    this.isConfirmed = false,
    List<int>? assignedCaretakerIds,
  }) : assignedCaretakerIds = assignedCaretakerIds ?? [];

  bool get hasData => sourceType != 'none' && hasRecordedAt;
  bool get isNoSensor => !hasData;
  bool get isSimulatedData => hasData && sourceType == 'simulator';
  bool get isManualData => hasData && sourceType == 'manual_input';
  bool get isRealSensorData => hasData && sourceType == 'iot_device';

  int get delayMinutes =>
      !hasData ? 0 : DateTime.now().difference(recordedAt).inMinutes;
  int get staleThresholdMinutes => sourceType == 'manual_input' ? 1440 : 60;
  bool get isStale => hasData && delayMinutes > staleThresholdMinutes;
  bool get isSensorOnline =>
      (sourceType == 'iot_device' || sourceType == 'simulator') &&
      hasData &&
      !isStale;
  bool get isTooDry => hasData && soilMoisture < moistureMin;
  bool get isTooWet => hasData && soilMoisture > moistureMax;
  bool get isOutOfThreshold => isTooDry || isTooWet;
  bool get needsFieldCheck =>
      hasData && !isStale && isOutOfThreshold && !isConfirmed;

  String get sourceBadgeLabel {
    switch (sourceType) {
      case 'iot_device':
        return 'Cảm biến thật';
      case 'simulator':
        return 'Dữ liệu mô phỏng';
      case 'manual_input':
        return 'Nhập tay';
      default:
        return 'Chưa gắn cảm biến';
    }
  }

  String get moistureDisplay =>
      hasData ? '${soilMoisture.toStringAsFixed(1)}%' : '--%';
  String get tempDisplay =>
      hasData ? '${temp.toStringAsFixed(1)}°C' : '--°C';

  String get statusLabel {
    if (!hasData) return 'Chưa gắn cảm biến';
    if (isStale) {
      return sourceType == 'manual_input'
          ? 'Số liệu nhập tay cũ'
          : 'Mất tín hiệu / số liệu cũ';
    }
    if (needsFieldCheck) {
      return isTooDry ? 'Cần tưới kiểm tra' : 'Ẩm cao – cần kiểm tra';
    }
    if (isOutOfThreshold && isConfirmed) return 'Đã kiểm tra';
    return 'Ổn định';
  }

  String get lastUpdatedLabel {
    if (!hasData) return 'Chưa có số liệu đo';
    final mins = delayMinutes < 0 ? 0 : delayMinutes;
    if (mins < 1) return 'Vừa cập nhật';
    if (mins < 60) return '$mins phút trước';
    final hours = mins ~/ 60;
    final rem = mins % 60;
    if (rem == 0) return '$hours giờ trước';
    return '$hours giờ $rem phút trước';
  }

  bool canAccess(UserProfile user) {
    if (user.role == UserRole.coopManager) return true;
    if (user.role == UserRole.farmer) return ownerId == user.id;
    return assignedCaretakerIds.contains(user.id);
  }

  factory FarmZone.fromJson(JsonMap json) {
    final rawCaretakers = json['assigned_caretaker_ids'];
    final List<int> parsedCaretakers = rawCaretakers is List
        ? rawCaretakers
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((e) => e > 0)
            .toList()
        : [];

    final tempVal = json['temp'] ?? json['temperature'];
    final rawId = json['id'];
    final rawOwnerId = json['owner_id'];
    final rawRecorded = json['recorded_at']?.toString();
    final parsedRecorded = (rawRecorded != null && rawRecorded.isNotEmpty)
        ? DateTime.tryParse(rawRecorded)?.toLocal()
        : null;
    final rawSource = (json['source_type'] ?? '').toString().trim().toLowerCase();
    final sourceType = rawSource.isNotEmpty
        ? rawSource
        : (parsedRecorded != null ? 'simulator' : 'none');
    final rawMoisture = (json['soil_moisture'] as num?)?.toDouble();
    final rawTemp = (tempVal as num?)?.toDouble();
    final hasValidData =
        sourceType != 'none' && parsedRecorded != null && rawMoisture != null;
    final rawPairedAt = json['device_paired_at']?.toString();

    String labelFallback;
    switch (sourceType) {
      case 'iot_device':
        labelFallback = 'Cảm biến thật';
        break;
      case 'simulator':
        labelFallback = 'Dữ liệu mô phỏng';
        break;
      case 'manual_input':
        labelFallback = 'Nhập tay';
        break;
      default:
        labelFallback = 'Chưa gắn cảm biến';
    }

    return FarmZone(
      id: rawId is int ? rawId : (int.tryParse(rawId?.toString() ?? '') ?? 0),
      ownerId: rawOwnerId is int
          ? rawOwnerId
          : (int.tryParse(rawOwnerId?.toString() ?? '') ?? 1),
      name: json['name']?.toString() ?? 'Khu vườn',
      cropType: json['crop_type']?.toString() ?? 'Canh tác tổng hợp VietGAP',
      nodeId: json['node_id']?.toString() ?? 'NODE-01',
      moistureMin: (json['moisture_min'] as num?)?.toDouble() ?? 60.0,
      moistureMax: (json['moisture_max'] as num?)?.toDouble() ?? 80.0,
      soilMoisture: rawMoisture ?? 0.0,
      temp: rawTemp ?? 0.0,
      recordedAt: parsedRecorded ?? DateTime.fromMillisecondsSinceEpoch(0),
      hasRecordedAt: hasValidData,
      sourceType: sourceType,
      sourceLabel: json['source_label']?.toString() ?? labelFallback,
      batteryPct: (json['battery_pct'] as num?)?.toInt(),
      isDevicePaired: json['is_device_paired'] == true,
      deviceTokenPrefix: json['device_token_prefix']?.toString(),
      devicePairedAt: (rawPairedAt != null && rawPairedAt.isNotEmpty)
          ? DateTime.tryParse(rawPairedAt)?.toLocal()
          : null,
      isConfirmed: json['is_confirmed'] == true,
      assignedCaretakerIds: parsedCaretakers,
    );
  }
}

class FieldLogEntry {
  final String id;
  final int zoneId;
  final String zoneName;
  final int authorId;
  final String authorName;
  final String note;
  final StringList imageDataUrls;
  final bool isConfirmed;
  final DateTime createdAt;
  bool isPendingSync;

  FieldLogEntry({
    required this.id,
    required this.zoneId,
    required this.zoneName,
    this.authorId = 1,
    required this.authorName,
    required this.note,
    StringList? imageDataUrls,
    required this.isConfirmed,
    required this.createdAt,
    this.isPendingSync = false,
  }) : imageDataUrls = imageDataUrls ?? [];

  JsonMap toJson() => {
        'id': id,
        'zone_id': zoneId,
        'zone_name': zoneName,
        'author_id': authorId,
        'author_name': authorName,
        'note': note,
        'image_data_urls': imageDataUrls,
        'is_confirmed': isConfirmed,
        'created_at': createdAt.toIso8601String(),
        'is_pending_sync': isPendingSync,
      };

  factory FieldLogEntry.fromJson(JsonMap json) {
    StringList imgs = [];
    if (json['image_data_urls'] is List) {
      imgs = (json['image_data_urls'] as List).map((e) => e.toString()).toList();
    } else if (json['image_urls'] is List) {
      imgs = (json['image_urls'] as List).map((e) => e.toString()).toList();
    } else if (json['image_data_url'] != null &&
        json['image_data_url'].toString().isNotEmpty) {
      imgs = [json['image_data_url'].toString()];
    }

    final rawZoneId = json['zone_id'];
    return FieldLogEntry(
      id: json['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      zoneId: rawZoneId is int
          ? rawZoneId
          : (int.tryParse(rawZoneId?.toString() ?? '') ?? 1),
      zoneName: json['zone_name']?.toString() ?? 'Khu A',
      authorId: int.tryParse(json['author_id']?.toString() ?? '') ?? 1,
      authorName: json['author_name']?.toString() ?? 'Nhân công chăm sóc',
      note: json['note']?.toString() ?? '',
      imageDataUrls: imgs,
      isConfirmed: json['is_confirmed'] ?? true,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      isPendingSync: json['is_pending_sync'] == true,
    );
  }
}

class MaterialItem {
  final int id;
  final String name;
  final String category;
  final String specUnit;
  final double? refPrice;
  final String composition;
  final String usageGuide;
  final String sourceName;
  final String sourceUrl;
  final String verifiedAt;
  final bool isApproved;

  MaterialItem({
    required this.id,
    required this.name,
    required this.category,
    required this.specUnit,
    this.refPrice,
    required this.composition,
    required this.usageGuide,
    required this.sourceName,
    required this.sourceUrl,
    required this.verifiedAt,
    required this.isApproved,
  });

  factory MaterialItem.fromJson(Map<String, dynamic> json) {
    return MaterialItem(
      id: (json['id'] as num).toInt(),
      name: (json['name'] ?? '').toString(),
      category: (json['category'] ?? 'Vật tư').toString(),
      specUnit: (json['spec_unit'] ?? 'Theo quy cách nguồn').toString(),
      refPrice: json['ref_price'] == null
          ? null
          : (json['ref_price'] as num).toDouble(),
      composition: (json['composition'] ?? '').toString(),
      usageGuide: (json['usage_guide'] ?? '').toString(),
      sourceName: (json['source_name'] ?? '').toString(),
      sourceUrl: (json['source_url'] ?? '').toString(),
      verifiedAt: (json['verified_at'] ?? '').toString(),
      isApproved: json['is_approved'] == true,
    );
  }
}

class SubscriptionTx {
  final int userId;
  final String vnpTxnRef;
  final String planCode;
  final String planName;
  final int amountVnd;
  final String status;
  final bool isSettled;
  final DateTime createdAt;

  SubscriptionTx({
    this.userId = 1,
    required this.vnpTxnRef,
    required this.planCode,
    required this.planName,
    required this.amountVnd,
    required this.status,
    required this.isSettled,
    required this.createdAt,
  });

  String get statusLabel {
    switch (status.toUpperCase()) {
      case 'PAID':
        return 'Thành công';
      case 'CANCELLED':
        return 'Đã hủy';
      case 'FAILED':
        return 'Thất bại';
      default:
        return 'Đang xác nhận';
    }
  }

  String get settledLabel => isSettled ? 'Đã kích hoạt gói' : 'Chờ xác nhận';

  factory SubscriptionTx.fromJson(JsonMap json) {
    final rawUserId = json['user_id'] ?? json['userId'];
    final rawAmount = json['amount_vnd'] ?? json['amountVnd'];
    final rawCreated = (json['created_at'] ?? json['createdAt'])?.toString() ?? '';

    return SubscriptionTx(
      userId: rawUserId is int
          ? rawUserId
          : (int.tryParse(rawUserId?.toString() ?? '') ?? 1),
      // vnpTxnRef: (json['vnp_txn_ref'] ?? json['vnpTxnRef'] ?? '').toString(),
      vnpTxnRef: (json['txn_ref'] ?? json['vnp_txn_ref'] ?? json['vnpTxnRef'] ?? '').toString(),
      planCode: (json['plan_code'] ?? json['planCode'] ?? '').toString(),
      planName: (json['plan_name'] ?? json['planName'] ?? '').toString(),
      amountVnd: rawAmount is num
          ? rawAmount.round()
          : (int.tryParse(rawAmount?.toString() ?? '') ?? 0),
      status: (json['status'] ?? 'PENDING').toString(),
      isSettled: json['is_settled'] == true || json['isSettled'] == true,
      // createdAt: DateTime.tryParse(rawCreated) ?? DateTime.now(),
      createdAt: DateTime.tryParse(rawCreated)?.toLocal() ?? DateTime.now(),
    );
  }
}

class AppNotification {
  final String title;
  final String subtitle;
  final bool isWarning;
  final int? targetTabIndex;
  final FarmZone? zone;

  const AppNotification({
    required this.title,
    required this.subtitle,
    this.isWarning = false,
    this.targetTabIndex,
    this.zone,
  });
}
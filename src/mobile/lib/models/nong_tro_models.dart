enum UserRole {
  farmer,
  caretaker,
  coopManager,
}

class UserProfile {
  final int id;
  final String username;
  final String fullName;
  final UserRole role;
  String planType;
  DateTime trialEndAt;

  UserProfile({
    required this.id,
    required this.username,
    required this.fullName,
    required this.role,
    required this.planType,
    required this.trialEndAt,
  });

  String get roleLabel {
    switch (role) {
      case UserRole.farmer:
        return 'Chủ nông hộ (B2C)';
      case UserRole.caretaker:
        return 'Người chăm sóc (Caretaker)';
      case UserRole.coopManager:
        return 'Quản lý HTX (B2B)';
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
        return 'Gói Ưu đãi Nông hộ (79.000đ/tháng – Mô phỏng • Tối đa 2 khu)';
      case 'COOP_499K':
        return 'Gói Tổ chức / HTX (499.000đ/tháng • Tối đa 6 khu)';
      default:
        return 'Dùng thử MVP 14 ngày (0đ)';
    }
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
  bool isConfirmed;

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
    this.isConfirmed = false,
  });

  int get delayMinutes => DateTime.now().difference(recordedAt).inMinutes;
  bool get isStale => delayMinutes > 60;
  bool get isOutOfThreshold => soilMoisture < moistureMin || soilMoisture > moistureMax;
  bool get needsFieldCheck => isOutOfThreshold && !isConfirmed;

  factory FarmZone.fromJson(Map<String, dynamic> json) {
    return FarmZone(
      id: json['id'] ?? 0,
      ownerId: json['owner_id'] ?? 1,
      name: json['name'] ?? 'Khu canh tác',
      cropType: json['crop_type'] ?? 'Dưa leo Baby VietGAP',
      nodeId: json['node_id'] ?? 'NODE_01',
      moistureMin: (json['moisture_min'] as num?)?.toDouble() ?? 60.0,
      moistureMax: (json['moisture_max'] as num?)?.toDouble() ?? 80.0,
      soilMoisture: (json['soil_moisture'] as num?)?.toDouble() ?? 65.0,
      temp: (json['temp'] as num?)?.toDouble() ?? 29.5,
      recordedAt: json['recorded_at'] != null
          ? (DateTime.tryParse(json['recorded_at'].toString()) ?? DateTime.now())
          : DateTime.now(),
      isConfirmed: json['is_confirmed'] ?? false,
    );
  }
}

class FieldLogEntry {
  final String id;
  final int zoneId;
  final String zoneName;
  final String authorName;
  final String note;
  final String? imageDataUrl;
  final bool isConfirmed;
  final DateTime createdAt;
  bool isPendingSync;

  FieldLogEntry({
    required this.id,
    required this.zoneId,
    required this.zoneName,
    required this.authorName,
    required this.note,
    this.imageDataUrl,
    required this.isConfirmed,
    required this.createdAt,
    this.isPendingSync = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'zone_id': zoneId,
        'zone_name': zoneName,
        'author_name': authorName,
        'note': note,
        'image_data_url': imageDataUrl,
        'is_confirmed': isConfirmed,
        'created_at': createdAt.toIso8601String(),
        'is_pending_sync': isPendingSync,
      };

  factory FieldLogEntry.fromJson(Map<String, dynamic> json) => FieldLogEntry(
        id: json['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
        zoneId: json['zone_id'] ?? 1,
        zoneName: json['zone_name'] ?? 'Khu A',
        authorName: json['author_name'] ?? 'Người chăm sóc',
        note: json['note'] ?? '',
        imageDataUrl: json['image_data_url'],
        isConfirmed: json['is_confirmed'] ?? true,
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ?? DateTime.now(),
        isPendingSync: json['is_pending_sync'] ?? false,
      );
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
}

class SubscriptionTx {
  final String vnpTxnRef;
  final String planCode;
  final String planName;
  final int amountVnd;
  final String status;
  final bool isSettled;
  final DateTime createdAt;

  SubscriptionTx({
    required this.vnpTxnRef,
    required this.planCode,
    required this.planName,
    required this.amountVnd,
    required this.status,
    required this.isSettled,
    required this.createdAt,
  });
}
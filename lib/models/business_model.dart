import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

/// Type given to new businesses (and to old records that have none).
const String defaultBusinessType = 'Garments';

const List<String> businessTypes = [
  'Garments',
  'Cloth House',
  'Boutique',
  'Footwear',
  'General Store',
  'Other',
];

const List<String> businessCurrencies = [
  'PKR',
  'INR',
  'AED',
  'SAR',
  'USD',
  'GBP',
  'EUR',
];

/// Dashboard period a business opens on. Stored by name.
const List<String> dashboardPeriods = ['daily', 'monthly', 'yearly', 'all'];

/// Business-wide preferences, shared by everyone on the team. Owner and
/// admins change them; salesmen only see them.
class BusinessSettings {
  /// Category the sale form and the new-product form start on
  /// (true = Theya, false = Inside).
  final bool defaultTheya;

  /// When false, a sale that needs more stock than is left is blocked
  /// instead of offering "Record anyway".
  final bool allowOverStockSales;

  /// Period the dashboard opens on, one of [dashboardPeriods].
  final String defaultDashboardPeriod;

  /// The business's time zone as minutes from UTC (e.g. 300 for UTC+5).
  /// Decides when a "day" starts for same-day rules, identically in the
  /// app and in the server rules. Null until set (older businesses).
  final int? utcOffsetMinutes;

  const BusinessSettings({
    this.defaultTheya = false,
    this.allowOverStockSales = true,
    this.defaultDashboardPeriod = 'daily',
    this.utcOffsetMinutes,
  });

  /// Settings for a new business created on this device.
  factory BusinessSettings.forThisDevice() => BusinessSettings(
    utcOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
  );

  BusinessSettings copyWith({
    bool? defaultTheya,
    bool? allowOverStockSales,
    String? defaultDashboardPeriod,
    int? utcOffsetMinutes,
  }) {
    return BusinessSettings(
      defaultTheya: defaultTheya ?? this.defaultTheya,
      allowOverStockSales: allowOverStockSales ?? this.allowOverStockSales,
      defaultDashboardPeriod:
          defaultDashboardPeriod ?? this.defaultDashboardPeriod,
      utcOffsetMinutes: utcOffsetMinutes ?? this.utcOffsetMinutes,
    );
  }

  Map<String, dynamic> toMap() => {
    'defaultTheya': defaultTheya,
    'allowOverStockSales': allowOverStockSales,
    'defaultDashboardPeriod': defaultDashboardPeriod,
    'utcOffsetMinutes': ?utcOffsetMinutes,
  };

  /// Missing or malformed values fall back to the defaults, so businesses
  /// created before settings existed behave as they always did.
  factory BusinessSettings.fromMap(Object? raw) {
    if (raw is! Map) return const BusinessSettings();
    final period = raw['defaultDashboardPeriod'];
    return BusinessSettings(
      defaultTheya: raw['defaultTheya'] == true,
      allowOverStockSales: raw['allowOverStockSales'] != false,
      defaultDashboardPeriod: dashboardPeriods.contains(period)
          ? period as String
          : 'daily',
      utcOffsetMinutes: (raw['utcOffsetMinutes'] as num?)?.toInt(),
    );
  }

  static BusinessSettings fromJsonString(Object? value) {
    if (value == null || value.toString().isEmpty) {
      return const BusinessSettings();
    }
    try {
      return BusinessSettings.fromMap(jsonDecode(value.toString()));
    } catch (_) {
      return const BusinessSettings();
    }
  }
}

class BusinessModel {
  final String id;
  final String name;
  final String type;
  final String currency;
  final DateTime createdAt;
  final String ownerId;
  final String? logoPath;
  final List<String> participantIds;
  final BusinessSettings settings;

  final bool isSynced;
  final DateTime? lastSyncAttempt;
  final bool isDeleted;

  BusinessModel({
    required this.id,
    required this.name,
    required this.type,
    required this.currency,
    required this.createdAt,
    required this.ownerId,
    this.logoPath,
    required this.participantIds,
    this.settings = const BusinessSettings(),
    required this.isSynced,
    this.lastSyncAttempt,
    required this.isDeleted,
  });

  BusinessModel copyWith({
    String? id,
    String? name,
    String? type,
    String? currency,
    DateTime? createdAt,
    String? ownerId,
    String? logoPath,

    /// Removes the logo (a null [logoPath] keeps the current one).
    bool clearLogoPath = false,
    List<String>? participantIds,
    BusinessSettings? settings,
    bool? isSynced,
    DateTime? lastSyncAttempt,
    bool? isDeleted,
  }) {
    return BusinessModel(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      currency: currency ?? this.currency,
      createdAt: createdAt ?? this.createdAt,
      ownerId: ownerId ?? this.ownerId,
      logoPath: clearLogoPath ? null : (logoPath ?? this.logoPath),
      participantIds: participantIds ?? this.participantIds,
      settings: settings ?? this.settings,
      isSynced: isSynced ?? this.isSynced,
      lastSyncAttempt: lastSyncAttempt ?? this.lastSyncAttempt,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }

  // ===================== FIRESTORE =====================
  /// What the app uploads. Leaves out [participantIds]: the server keeps the
  /// roster (onParticipantWritten) and the rules refuse any client change to
  /// it, so sending a stale cached copy would get the whole edit refused.
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'currency': currency,
      'createdAt': Timestamp.fromDate(createdAt),
      'ownerId': ownerId,
      'logoPath': logoPath,
      'settings': settings.toMap(),
    };
  }

  factory BusinessModel.fromMap(Map<String, dynamic> map) {
    return BusinessModel(
      id: map['id'] ?? '',
      name: map['name'] ?? '',
      type: map['type'] ?? defaultBusinessType,
      currency: map['currency'] ?? 'PKR',
      createdAt: (map['createdAt'] as Timestamp).toDate(),
      ownerId: map['ownerId'] ?? '',
      logoPath: map['logoPath'],
      participantIds: List<String>.from(map['participantIds'] ?? []),
      settings: BusinessSettings.fromMap(map['settings']),
      isSynced: true,
      isDeleted: false,
    );
  }

  // ===================== LOCAL DB (SQLite) =====================
  Map<String, dynamic> toJsonDb() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'currency': currency,
      'createdAt': createdAt.toIso8601String(),
      'ownerId': ownerId,
      'logoPath': logoPath,
      'participantIds': participantIds.join(','), // CSV for SQLite
      'settings': jsonEncode(settings.toMap()),
      'isSynced': isSynced ? 1 : 0,
      'lastSyncAttempt': lastSyncAttempt?.toIso8601String(),
      'isDeleted': isDeleted ? 1 : 0,
    };
  }

  factory BusinessModel.fromJsonDb(Map<String, dynamic> json) {
    return BusinessModel(
      id: json['id'],
      name: json['name'] ?? '',
      type: json['type'] ?? defaultBusinessType,
      currency: json['currency'] ?? 'PKR',
      createdAt: DateTime.parse(json['createdAt']),
      ownerId: json['ownerId'] ?? '',
      logoPath: json['logoPath'],
      participantIds:
          (json['participantIds'] as String?)
              ?.split(',')
              .where((s) => s.isNotEmpty)
              .toList() ??
          [],
      settings: BusinessSettings.fromJsonString(json['settings']),
      isSynced: (json['isSynced'] ?? 0) == 1,
      lastSyncAttempt: json['lastSyncAttempt'] != null
          ? DateTime.parse(json['lastSyncAttempt'])
          : null,
      isDeleted: (json['isDeleted'] ?? 0) == 1,
    );
  }
}

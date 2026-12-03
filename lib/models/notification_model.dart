import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

/// One entry in the user's notification center
/// (users/{uid}/notifications/{id}).
///
/// Written only by Cloud Functions. The server owns the wording ([title],
/// [body], also used for the push); the app decides icon and actions from
/// [type] (see `lib/notifications/notification_kinds.dart`), using [data]
/// for anything an action needs.
class NotificationModel {
  final String id;
  final String userId;
  final String? businessId;

  /// Kind of notification, e.g. 'team.invite'. Unknown kinds still show
  /// with their title and body.
  final String type;
  final String title;
  final String body;
  final Map<String, dynamic> data;

  final DateTime createdAt;
  final DateTime? readAt;
  final bool isRead;

  final bool isSynced;
  final bool isDeleted;
  final DateTime? lastSyncAttempt;

  NotificationModel({
    required this.id,
    required this.userId,
    this.businessId,
    this.type = '',
    required this.title,
    required this.body,
    this.data = const {},
    required this.createdAt,
    this.readAt,
    this.isRead = false,
    this.isSynced = false,
    this.isDeleted = false,
    this.lastSyncAttempt,
  });

  NotificationModel copyWith({
    Map<String, dynamic>? data,
    DateTime? readAt,
    bool? isRead,
    bool? isSynced,
    bool? isDeleted,
    DateTime? lastSyncAttempt,
  }) {
    return NotificationModel(
      id: id,
      userId: userId,
      businessId: businessId,
      type: type,
      title: title,
      body: body,
      data: data ?? this.data,
      createdAt: createdAt,
      readAt: readAt ?? this.readAt,
      isRead: isRead ?? this.isRead,
      isSynced: isSynced ?? this.isSynced,
      isDeleted: isDeleted ?? this.isDeleted,
      lastSyncAttempt: lastSyncAttempt ?? this.lastSyncAttempt,
    );
  }

  /// The only fields the user may change in the cloud.
  Map<String, dynamic> toReadStateMap() => {
    'isRead': isRead,
    'readAt': readAt != null ? Timestamp.fromDate(readAt!) : null,
  };

  factory NotificationModel.fromMap(Map<String, dynamic> map) {
    return NotificationModel(
      id: map['id'] ?? '',
      userId: map['userId'] ?? '',
      businessId: map['businessId'],
      type: map['type']?.toString() ?? '',
      title: map['title'] ?? '',
      body: map['body'] ?? '',
      data: map['data'] is Map ? Map<String, dynamic>.from(map['data']) : {},
      // Null for a moment while the server timestamp is pending.
      createdAt: _date(map['createdAt']) ?? DateTime.now(),
      readAt: _date(map['readAt']),
      isRead: map['isRead'] == true,
      isSynced: true,
    );
  }

  static DateTime? _date(Object? v) {
    if (v is Timestamp) return v.toDate();
    if (v is String) return DateTime.tryParse(v);
    return null;
  }

  // ===================== LOCAL SQLITE =====================
  Map<String, dynamic> toJsonDb() {
    return {
      'id': id,
      'userId': userId,
      'businessId': businessId,
      'type': type,
      'title': title,
      'body': body,
      'data': json.encode(data),
      'createdAt': createdAt.toIso8601String(),
      'readAt': readAt?.toIso8601String(),
      'isRead': isRead ? 1 : 0,
      'isSynced': isSynced ? 1 : 0,
      'isDeleted': isDeleted ? 1 : 0,
      'lastSyncAttempt': lastSyncAttempt?.toIso8601String(),
    };
  }

  factory NotificationModel.fromJsonDb(Map<String, dynamic> row) {
    Map<String, dynamic> data = {};
    try {
      final decoded = json.decode(row['data']?.toString() ?? '{}');
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return NotificationModel(
      id: row['id'] ?? '',
      userId: row['userId'] ?? '',
      businessId: row['businessId'],
      type: row['type']?.toString() ?? '',
      title: row['title'] ?? '',
      body: row['body'] ?? '',
      data: data,
      createdAt: DateTime.parse(row['createdAt']),
      readAt: row['readAt'] != null ? DateTime.tryParse(row['readAt']) : null,
      isRead: (row['isRead'] ?? 0) == 1,
      isSynced: (row['isSynced'] ?? 0) == 1,
      isDeleted: (row['isDeleted'] ?? 0) == 1,
      lastSyncAttempt: row['lastSyncAttempt'] != null
          ? DateTime.tryParse(row['lastSyncAttempt'])
          : null,
    );
  }
}

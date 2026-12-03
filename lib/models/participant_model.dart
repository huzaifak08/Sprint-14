import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_grant.dart';

/// Where a team link stands. Joining needs consent: a link starts as
/// [invited] and only the invited user can move it to [active] or
/// [declined]. Links made before invites existed count as [active].
abstract final class MemberStatus {
  static const invited = 'invited';
  static const active = 'active';
  static const declined = 'declined';

  static String normalize(Object? raw) =>
      raw == invited || raw == declined ? raw as String : active;
}

class ParticipantModel {
  final String id;
  final String businessId;
  final String userId;

  /// Stored role id, normalized on read ('admin' becomes 'manager').
  final String role;

  /// False while suspended (only meaningful for accepted members).
  final bool isActive;
  final DateTime assignedAt;

  /// One of [MemberStatus].
  final String status;

  /// Who sent the invite ('' for links made before invites existed).
  final String invitedBy;

  /// Extra permissions on top of the role (permission -> grant).
  final Map<Permission, PermissionGrant> grants;

  // 🔁 Sync tracking fields consistent with your other models
  final bool isSynced;
  final bool isDeleted;
  final DateTime? lastSyncAttempt;

  ParticipantModel({
    required this.id,
    required this.businessId,
    required this.userId,
    required this.role,
    required this.isActive,
    required this.assignedAt,
    this.status = MemberStatus.active,
    this.invitedBy = '',
    this.grants = const {},
    required this.isSynced,
    required this.isDeleted,
    this.lastSyncAttempt,
  });

  /// The member's role, or null when this app version doesn't know it.
  /// Use `BusinessAccess` for permission decisions, not this directly.
  BusinessRole? get businessRole => BusinessRoles.fromId(role);

  bool get isPending => status == MemberStatus.invited;
  bool get isDeclined => status == MemberStatus.declined;

  /// Accepted the invite (may still be suspended, see [isActive]).
  bool get hasJoined => status == MemberStatus.active;

  // ===================== copyWith =====================
  ParticipantModel copyWith({
    String? id,
    String? businessId,
    String? userId,
    String? role,
    bool? isActive,
    DateTime? assignedAt,
    String? status,
    String? invitedBy,
    Map<Permission, PermissionGrant>? grants,
    bool? isSynced,
    bool? isDeleted,
    DateTime? lastSyncAttempt,
  }) {
    return ParticipantModel(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      userId: userId ?? this.userId,
      role: role ?? this.role,
      isActive: isActive ?? this.isActive,
      assignedAt: assignedAt ?? this.assignedAt,
      status: status ?? this.status,
      invitedBy: invitedBy ?? this.invitedBy,
      grants: grants ?? this.grants,
      isSynced: isSynced ?? this.isSynced,
      isDeleted: isDeleted ?? this.isDeleted,
      lastSyncAttempt: lastSyncAttempt ?? this.lastSyncAttempt,
    );
  }

  // ===================== FIRESTORE / CLOUD =====================
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'businessId': businessId,
      'userId': userId,
      'role': role,
      'isActive': isActive,
      'assignedAt': Timestamp.fromDate(assignedAt),
      'status': status,
      'invitedBy': invitedBy,
      'grants': {for (final g in grants.values) g.permission.key: g.toMap()},
      // Note: Cloud Firestore tracks structural parameters, local sync engine flags stay local
    };
  }

  factory ParticipantModel.fromMap(Map<String, dynamic> map) {
    return ParticipantModel(
      id: map['id'] ?? '',
      businessId: map['businessId'] ?? '',
      userId: map['userId'] ?? '',
      role: BusinessRoles.normalizeId(map['role']?.toString() ?? 'salesman'),
      isActive: map['isActive'] ?? true,
      assignedAt: map['assignedAt'] is Timestamp
          ? (map['assignedAt'] as Timestamp).toDate()
          : DateTime.now(),
      status: MemberStatus.normalize(map['status']),
      invitedBy: map['invitedBy']?.toString() ?? '',
      grants: PermissionGrant.parseAll(map['grants']),
      isSynced: true,
      isDeleted: false,
      lastSyncAttempt: null,
    );
  }

  // ===================== LOCAL CACHE / SQLITE =====================
  Map<String, dynamic> toJsonDb() {
    return {
      'id': id,
      'businessId': businessId,
      'userId': userId,
      'role': role,
      'isActive': isActive ? 1 : 0,
      'assignedAt': assignedAt.toIso8601String(),
      'status': status,
      'invitedBy': invitedBy,
      'grants': jsonEncode({
        for (final g in grants.values) g.permission.key: g.toJson(),
      }),
      'isSynced': isSynced ? 1 : 0,
      'isDeleted': isDeleted ? 1 : 0,
      'lastSyncAttempt': lastSyncAttempt?.toIso8601String(),
    };
  }

  factory ParticipantModel.fromJsonDb(Map<String, dynamic> json) {
    return ParticipantModel(
      id: json['id'] ?? '',
      businessId: json['businessId'] ?? '',
      userId: json['userId'] ?? '',
      role: BusinessRoles.normalizeId(json['role']?.toString() ?? 'salesman'),
      isActive: (json['isActive'] ?? 1) == 1,
      assignedAt: DateTime.parse(json['assignedAt']),
      status: MemberStatus.normalize(json['status']),
      invitedBy: json['invitedBy']?.toString() ?? '',
      grants: _parseDbGrants(json['grants']),
      isSynced: (json['isSynced'] ?? 0) == 1,
      isDeleted: (json['isDeleted'] ?? 0) == 1,
      lastSyncAttempt: json['lastSyncAttempt'] != null
          ? DateTime.parse(json['lastSyncAttempt'])
          : null, // 🔥 ISO string parser fallback
    );
  }

  static Map<Permission, PermissionGrant> _parseDbGrants(Object? value) {
    if (value == null || value.toString().isEmpty) return const {};
    try {
      return PermissionGrant.parseAll(jsonDecode(value.toString()));
    } catch (_) {
      return const {};
    }
  }

  // ===================== STRINGS & EQUALITY =====================
  String toJson() => json.encode(toJsonDb());

  factory ParticipantModel.fromJson(String source) =>
      ParticipantModel.fromJsonDb(json.decode(source));

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ParticipantModel &&
        other.id == id &&
        other.businessId == businessId &&
        other.userId == userId &&
        other.role == role &&
        other.isActive == isActive &&
        other.status == status &&
        other.assignedAt == assignedAt &&
        other.isSynced == isSynced &&
        other.isDeleted == isDeleted &&
        other.lastSyncAttempt == lastSyncAttempt;
  }

  @override
  int get hashCode {
    return id.hashCode ^
        businessId.hashCode ^
        userId.hashCode ^
        role.hashCode ^
        isActive.hashCode ^
        status.hashCode ^
        assignedAt.hashCode ^
        isSynced.hashCode ^
        isDeleted.hashCode ^
        lastSyncAttempt.hashCode;
  }

  @override
  String toString() {
    return 'ParticipantModel(id: $id, role: $role, userId: $userId, lastSyncAttempt: $lastSyncAttempt)';
  }
}

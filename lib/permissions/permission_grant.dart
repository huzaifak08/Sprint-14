import 'package:cloud_firestore/cloud_firestore.dart';

import 'permission.dart';

/// An extra permission given to one team member on top of their role,
/// for good ([expiresAt] null) or until a set time.
///
/// Stored on the member record as a map keyed by permission key, so the
/// security rules can look one up directly:
/// `grants: { 'products.manage': { grantedBy, grantedAt, expiresAt } }`.
class PermissionGrant {
  final Permission permission;
  final String grantedBy;
  final DateTime grantedAt;
  final DateTime? expiresAt;

  const PermissionGrant({
    required this.permission,
    required this.grantedBy,
    required this.grantedAt,
    this.expiresAt,
  });

  bool get isPermanent => expiresAt == null;

  /// Whether the grant is in effect at [now].
  bool isActiveAt(DateTime now) =>
      expiresAt == null || now.isBefore(expiresAt!);

  // ---- Firestore: Timestamps ----
  Map<String, dynamic> toMap() => {
    'grantedBy': grantedBy,
    'grantedAt': Timestamp.fromDate(grantedAt),
    'expiresAt': expiresAt == null ? null : Timestamp.fromDate(expiresAt!),
  };

  // ---- SQLite (as JSON): ISO strings ----
  Map<String, dynamic> toJson() => {
    'grantedBy': grantedBy,
    'grantedAt': grantedAt.toIso8601String(),
    'expiresAt': expiresAt?.toIso8601String(),
  };

  /// Parses one grant from either storage format. Returns null for unknown
  /// permissions or malformed data, which are then ignored.
  static PermissionGrant? tryParse(String key, Object? raw) {
    final permission = Permission.fromKey(key);
    if (permission == null || raw is! Map) return null;
    final grantedAt = _date(raw['grantedAt']);
    if (grantedAt == null) return null;
    return PermissionGrant(
      permission: permission,
      grantedBy: raw['grantedBy']?.toString() ?? '',
      grantedAt: grantedAt,
      expiresAt: _date(raw['expiresAt']),
    );
  }

  /// Reads a stored grants map (`key -> grant`) into permission -> grant.
  static Map<Permission, PermissionGrant> parseAll(Object? raw) {
    if (raw is! Map) return const {};
    final result = <Permission, PermissionGrant>{};
    raw.forEach((key, value) {
      final grant = tryParse(key.toString(), value);
      if (grant != null) result[grant.permission] = grant;
    });
    return result;
  }

  static DateTime? _date(Object? v) {
    if (v is Timestamp) return v.toDate();
    if (v is String) return DateTime.tryParse(v);
    return null;
  }
}

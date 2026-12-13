import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/sale_model.dart';

import 'business_role.dart';
import 'permission.dart';
import 'permission_grant.dart';

/// What the signed-in user may do in one business: their role's permissions
/// plus any extra permissions that haven't expired.
///
/// This is the only thing screens and notifiers should consult; it never
/// exposes role names for decisions. The Firestore rules enforce the same
/// limits on the server.
class BusinessAccess {
  /// The user this access belongs to ('' when signed out).
  final String userId;

  /// Null when the user isn't (or isn't yet known to be) an active member,
  /// or has a role this app version doesn't know. Such users can do nothing.
  final BusinessRole? role;

  /// Extra permissions given to this member, including expired ones.
  final Map<Permission, PermissionGrant> grants;

  /// The business's time zone (minutes from UTC) for same-day rules, as the
  /// server rules use it. Null (older businesses) means UTC, exactly like
  /// the rules, so the app never offers a delete the server would refuse.
  final int? utcOffsetMinutes;

  const BusinessAccess({
    required this.userId,
    required this.role,
    this.grants = const {},
    this.utcOffsetMinutes,
  });

  /// No access at all: while loading, signed out, or not a member.
  static const none = BusinessAccess(userId: '', role: null);

  bool get isMember => role != null;
  bool get isOwner => role?.isOwner ?? false;
  int get rank => role?.rank ?? 0;

  /// Whether the user has [permission] at [now] (defaults to the current
  /// time), from their role or from an extra permission still in effect.
  bool can(Permission permission, {DateTime? now}) {
    final r = role;
    if (r == null) return false;
    if (r.permissions.contains(permission)) return true;
    final grant = grants[permission];
    return grant != null && grant.isActiveAt(now ?? DateTime.now());
  }

  /// True when the user has at least one of [permissions].
  bool canAny(Iterable<Permission> permissions) => permissions.any(can);

  /// Earliest moment an extra permission runs out, so callers can refresh
  /// exactly then. Null when nothing is due to expire.
  DateTime? nextExpiry({DateTime? now}) {
    final t = now ?? DateTime.now();
    DateTime? next;
    for (final g in grants.values) {
      final e = g.expiresAt;
      if (e == null || !e.isAfter(t)) continue;
      if (next == null || e.isBefore(next)) next = e;
    }
    return next;
  }

  // ===================== TEAM (rank rules) =====================

  /// Whether the user can change role, suspend, restore or remove a member
  /// with [target] role. Only strictly lower ranks can be managed, so equals
  /// can't act on each other and nobody can act on the owner.
  bool canManageMember(BusinessRole? target) {
    final r = role;
    if (r == null || target == null) return false;
    return can(Permission.teamManage) && r.outranks(target);
  }

  /// Roles the user may invite people as, or move a member to: every
  /// assignable role ranked below their own.
  List<BusinessRole> get assignableRoles {
    final r = role;
    if (r == null) return const [];
    return BusinessRoles.assignable.where(r.outranks).toList();
  }

  /// Whether the user can give [permission] to a member with [target] role:
  /// they need `team.grant`, must outrank the member, must hold the
  /// permission themselves, and it must be one that can be given.
  bool canGrant(Permission permission, BusinessRole? target) {
    final r = role;
    if (r == null || target == null) return false;
    return permission.grantable &&
        can(Permission.teamGrant) &&
        r.outranks(target) &&
        can(permission);
  }

  /// Whether the user can take extra permissions back from [target].
  bool canRevokeFrom(BusinessRole? target) {
    final r = role;
    if (r == null || target == null) return false;
    return can(Permission.teamGrant) && r.outranks(target);
  }

  // ===================== ENTRIES (own, same day) =====================

  /// Whether the user can delete an entry recorded by [recordedById] at
  /// [recordedAt]: always with [any]; with [own] only for their own entries
  /// recorded today. Entries without a recording time (made before it was
  /// tracked) can only be deleted with [any].
  bool canDeleteEntry({
    required Permission any,
    required Permission own,
    required String recordedById,
    required DateTime? recordedAt,
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    if (can(any, now: t)) return true;
    if (!can(own, now: t)) return false;
    if (recordedById.isEmpty || recordedById != userId) return false;
    return recordedAt != null && _sameDay(recordedAt, t, utcOffsetMinutes);
  }

  bool canDeleteSale(SaleModel sale, {DateTime? now}) => canDeleteEntry(
    any: Permission.salesDeleteAny,
    own: Permission.salesDeleteOwn,
    recordedById: sale.recordedById,
    recordedAt: sale.recordedAt,
    now: now,
  );

  bool canDeleteExpense(ExpenseModel expense, {DateTime? now}) =>
      canDeleteEntry(
        any: Permission.expensesDeleteAny,
        own: Permission.expensesDeleteOwn,
        recordedById: expense.recordedById,
        recordedAt: expense.recordedAt,
        now: now,
      );

  /// Same calendar day in the business's time zone (UTC when not set,
  /// matching `localDay` in firestore.rules).
  static bool _sameDay(DateTime a, DateTime b, int? offsetMinutes) {
    DateTime shift(DateTime d) =>
        d.toUtc().add(Duration(minutes: offsetMinutes ?? 0));
    final x = shift(a), y = shift(b);
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }
}

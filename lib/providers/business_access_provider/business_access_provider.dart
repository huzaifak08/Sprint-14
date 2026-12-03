import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';

part 'business_access_provider.g.dart';

/// What the signed-in user may do in [businessId].
///
/// Synchronous on purpose: until the business and team have loaded it is
/// [BusinessAccess.none] (no permissions), never a loading state, so screens
/// don't flicker and nobody briefly gets buttons they shouldn't have.
/// Rebuilds when the business, the team or the user change, and on its own
/// the moment an extra permission expires.
@riverpod
BusinessAccess businessAccess(Ref ref, String businessId) {
  final uid = ref.watch(authControllerProvider).value?.uid;
  if (uid == null || businessId.isEmpty) return BusinessAccess.none;

  final businesses = ref.watch(businessProvider).value;
  final business = businesses?.where((b) => b.id == businessId).firstOrNull;
  if (business == null) return BusinessAccess.none;

  final offset = business.settings.utcOffsetMinutes;
  if (business.ownerId == uid) {
    return BusinessAccess(
      userId: uid,
      role: BusinessRoles.owner,
      utcOffsetMinutes: offset,
    );
  }

  final team = ref.watch(participantProvider(businessId)).value;
  final member = team?.where((p) => p.userId == uid).firstOrNull;
  if (member == null ||
      !member.hasJoined ||
      !member.isActive ||
      member.isDeleted) {
    return BusinessAccess.none;
  }

  final access = BusinessAccess(
    userId: uid,
    role: member.businessRole,
    grants: member.grants,
    utcOffsetMinutes: offset,
  );

  // Recompute exactly when the next extra permission runs out.
  final expiry = access.nextExpiry();
  if (expiry != null) {
    final timer = Timer(
      expiry.difference(DateTime.now()) + const Duration(seconds: 1),
      ref.invalidateSelf,
    );
    ref.onDispose(timer.cancel);
  }

  return access;
}

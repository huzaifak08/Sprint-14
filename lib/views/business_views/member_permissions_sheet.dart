import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/components/role_badge.dart';
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_denied.dart';
import 'package:digital_munshi/permissions/permission_grant.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';

/// Opens the extra-permissions sheet for [userId] in [businessId].
Future<void> showMemberPermissionsSheet(
  BuildContext context, {
  required String businessId,
  required String userId,
}) {
  return showAppSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: sheetColor(Theme.of(context)),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) =>
        MemberPermissionsSheet(businessId: businessId, userId: userId),
  );
}

/// How long an extra permission lasts. [duration] null with [custom] false
/// means for good.
class _Length {
  final String label;
  final Duration? duration;
  final bool custom;
  const _Length(this.label, this.duration, {this.custom = false});
}

const _lengths = [
  _Length('5 hours', Duration(hours: 5)),
  _Length('24 hours', Duration(hours: 24)),
  _Length('7 days', Duration(days: 7)),
  _Length('Custom…', null, custom: true),
  _Length('Until removed', null),
];

/// Section a permission is listed under, from its key ('sales.edit' ->
/// 'Sales'). Settings are listed with the business.
String _sectionOf(Permission p) {
  final prefix = p.key.split('.').first;
  if (prefix == 'settings') return 'Business';
  return '${prefix[0].toUpperCase()}${prefix.substring(1)}';
}

/// Extra permissions of one team member: what they have on top of their
/// role, until when, and (for someone allowed) giving or taking them back.
class MemberPermissionsSheet extends ConsumerWidget {
  final String businessId;
  final String userId;

  const MemberPermissionsSheet({
    super.key,
    required this.businessId,
    required this.userId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final access = ref.watch(businessAccessProvider(businessId));
    final member = ref
        .watch(participantProvider(businessId))
        .value
        ?.where((p) => p.userId == userId)
        .firstOrNull;
    final user = ref.watch(userProvider(userId)).value;

    if (member == null) {
      return const SizedBox(
        height: 200,
        child: Center(child: Text("This member is no longer on the team.")),
      );
    }
    final role = member.businessRole;
    final canRevoke = access.canRevokeFrom(role);

    // Extras only make sense for what the role doesn't already include.
    final candidates = Permission.values
        .where((p) => p.grantable && !(role?.permissions.contains(p) ?? false))
        .toList();
    final sections = <String, List<Permission>>{};
    for (final p in candidates) {
      sections.putIfAbsent(_sectionOf(p), () => []).add(p);
    }
    final name = (user?.name.isNotEmpty ?? false) ? user!.name : 'This member';

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[400],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              const Expanded(
                child: Text(
                  "Extra permissions",
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                ),
              ),
              RoleBadge(member.role),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            "Let $name do more than their role allows, for good or for a "
            "while. They're told each time.",
            style: TextStyle(color: Colors.grey[600], fontSize: 13),
          ),
          if (!member.hasJoined)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text(
                "Extra permissions can be given once they accept the invite.",
                style: TextStyle(color: Colors.orange),
              ),
            ),
          for (final entry in sections.entries) ...[
            const SizedBox(height: 18),
            Text(
              entry.key.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
                color: theme.colorScheme.onSecondary.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 6),
            for (final p in entry.value)
              _PermissionRow(
                permission: p,
                grant: member.grants[p],
                canGive: member.hasJoined && access.canGrant(p, role),
                canRevoke: canRevoke,
                onGive: () => _give(context, ref, member, p),
                onRevoke: () => _revoke(ref, member, p),
              ),
          ],
          if (candidates.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text("Their role already includes everything."),
            ),
        ],
      ),
    );
  }

  Future<void> _give(
    BuildContext context,
    WidgetRef ref,
    ParticipantModel member,
    Permission permission,
  ) async {
    final notifier = ref.read(participantProvider(businessId).notifier);
    final choice = await _pickLength(context, permission);
    if (choice == null) return;
    try {
      await notifier.grantPermission(
        businessId: businessId,
        userId: member.userId,
        permission: permission,
        expiresAt: choice.expiresAt,
      );
    } on PermissionDenied catch (e) {
      AppToast.error(e.toString());
    } catch (e) {
      AppToast.error("That permission couldn't be given.");
    }
  }

  Future<void> _revoke(
    WidgetRef ref,
    ParticipantModel member,
    Permission permission,
  ) async {
    try {
      await ref
          .read(participantProvider(businessId).notifier)
          .revokePermission(
            businessId: businessId,
            userId: member.userId,
            permission: permission,
          );
    } on PermissionDenied catch (e) {
      AppToast.error(e.toString());
    } catch (e) {
      AppToast.error("That permission couldn't be taken back.");
    }
  }

  /// Asks how long to give [permission] for. Null when cancelled.
  Future<({DateTime? expiresAt})?> _pickLength(
    BuildContext context,
    Permission permission,
  ) async {
    final length = await showAppSheet<_Length>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                "Give \"${permission.label}\" for",
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final l in _lengths)
              ListTile(
                leading: Icon(
                  l.custom
                      ? Icons.edit_calendar_outlined
                      : l.duration == null
                      ? Icons.all_inclusive_rounded
                      : Icons.timer_outlined,
                ),
                title: Text(l.label),
                onTap: () => Navigator.pop(context, l),
              ),
          ],
        ),
      ),
    );
    if (length == null || !context.mounted) return null;
    if (!length.custom) {
      final d = length.duration;
      return (expiresAt: d == null ? null : DateTime.now().add(d));
    }

    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      builder: glassDialogBuilder,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      initialDate: now.add(const Duration(days: 1)),
      helpText: 'Until which day?',
    );
    if (date == null || !context.mounted) return null;
    final time = await showTimePicker(
      context: context,
      builder: glassDialogBuilder,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
      helpText: 'Until what time?',
    );
    if (time == null) return null;
    final end = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (!end.isAfter(DateTime.now())) {
      AppToast.error("Pick a time in the future.");
      return null;
    }
    return (expiresAt: end);
  }
}

class _PermissionRow extends StatelessWidget {
  final Permission permission;
  final PermissionGrant? grant;
  final bool canGive;
  final bool canRevoke;
  final VoidCallback onGive;
  final VoidCallback onRevoke;

  const _PermissionRow({
    required this.permission,
    required this.grant,
    required this.canGive,
    required this.canRevoke,
    required this.onGive,
    required this.onRevoke,
  });

  static final _when = DateFormat('EEE d MMM, h:mm a');

  @override
  Widget build(BuildContext context) {
    final g = grant;
    final now = DateTime.now();
    final active = g != null && g.isActiveAt(now);
    final expired = g != null && !active;

    final String status;
    final Color statusColor;
    if (g == null) {
      status = "Not given";
      statusColor = Colors.grey;
    } else if (g.isPermanent) {
      status = "Given until removed";
      statusColor = Colors.green;
    } else if (active) {
      status = "Until ${_when.format(g.expiresAt!)} (${_left(g.expiresAt!)})";
      statusColor = Colors.green;
    } else {
      status = "Ended ${_when.format(g.expiresAt!)}";
      statusColor = Colors.grey;
    }

    Widget? trailing;
    if (active && canRevoke) {
      trailing = TextButton(
        onPressed: onRevoke,
        style: TextButton.styleFrom(foregroundColor: Colors.red),
        child: const Text("Remove"),
      );
    } else if (!active && canGive) {
      trailing = FilledButton.tonal(
        onPressed: onGive,
        child: Text(expired ? "Give again" : "Give"),
      );
    }

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        active ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
        color: active ? Colors.green : Colors.grey,
      ),
      title: Text(permission.label),
      subtitle: Text(
        status,
        style: TextStyle(fontSize: 12, color: statusColor),
      ),
      trailing: trailing,
      // Tapping an active timed grant changes how long it lasts.
      onTap: active && canGive ? onGive : null,
    );
  }

  static String _left(DateTime end) {
    final d = end.difference(DateTime.now());
    if (d.inDays >= 2) return "${d.inDays} days left";
    if (d.inHours >= 1) return "${d.inHours}h left";
    return "${d.inMinutes.clamp(1, 59)}m left";
  }
}

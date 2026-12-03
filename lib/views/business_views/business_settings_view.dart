import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/responses/user_business_permissions.dart';
import 'package:digital_munshi/views/business_views/participants_management_view.dart';

final _date = DateFormat('d MMM yyyy');

const _periodLabels = {
  'daily': 'Day',
  'monthly': 'Month',
  'yearly': 'Year',
  'all': 'All time',
};

/// Business settings: details, team roster and business-wide preferences.
/// Everyone on the team can open it; only the owner and admins can change
/// preferences.
class BusinessSettingsView extends ConsumerWidget {
  final String businessId;
  const BusinessSettingsView({super.key, required this.businessId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final businessAsync = ref.watch(singleBusinessProvider(businessId));
    final role =
        ref.watch(currentBusinessRoleProvider(businessId)).value ??
        UserBusinessPermissions(role: 'none');

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "BUSINESS SETTINGS",
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 14,
            letterSpacing: 2,
          ),
        ),
        centerTitle: true,
        elevation: 0,
      ),
      // Saving a setting updates the business, which reloads this provider.
      // Keep showing the current data meanwhile; swapping in a spinner would
      // rebuild the list (blink) and reset the scroll position.
      body: businessAsync.when(
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const Center(child: Text("Business not found")),
        data: (business) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _HeaderCard(business: business, role: role),
            const SizedBox(height: 24),
            const _SectionLabel("OVERVIEW"),
            _OverviewCard(business: business),
            const SizedBox(height: 24),
            _TeamSection(business: business, role: role),
            const SizedBox(height: 24),
            const _SectionLabel("SALE PREFERENCES"),
            _PreferencesCard(
              business: business,
              canEdit: role.hasAdminPrivileges,
            ),
            if (role.isOwner) ...[
              const SizedBox(height: 24),
              const _SectionLabel("DANGER ZONE"),
              _DangerZone(business: business),
            ],
          ],
        ),
      ),
    );
  }
}

// =========================================================================
// SHARED BITS
// =========================================================================

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A Material (not a decorated Container) so the ListTiles inside can
    // paint their ink splashes on it.
    return Material(
      color: theme.colorScheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: theme.colorScheme.primary.withValues(alpha: 0.08),
        ),
      ),
      child: child,
    );
  }
}

String _roleLabel(String role) {
  switch (role) {
    case 'owner':
      return 'Owner';
    case 'admin':
      return 'Admin';
    case 'salesman':
      return 'Salesman';
    default:
      return 'Member';
  }
}

Color _roleColor(String role) {
  switch (role) {
    case 'owner':
      return const Color(0xFFB7791F);
    case 'admin':
      return const Color(0xFF3B6FD8);
    default:
      return const Color(0xFF2E9E5B);
  }
}

class _RoleBadge extends StatelessWidget {
  final String role;
  const _RoleBadge(this.role);

  @override
  Widget build(BuildContext context) {
    final color = _roleColor(role);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        _roleLabel(role).toUpperCase(),
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
          color: color,
        ),
      ),
    );
  }
}

// =========================================================================
// HEADER
// =========================================================================

class _HeaderCard extends StatelessWidget {
  final BusinessModel business;
  final UserBusinessPermissions role;
  const _HeaderCard({required this.business, required this.role});

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            AppNetworkImage(
              path: business.logoPath,
              size: 60,
              isCircle: false,
              borderRadius: 16,
              fallbackLetter: business.name.isNotEmpty ? business.name[0] : 'B',
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    business.name.toUpperCase(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "${business.type} • ${business.currency}",
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text(
                        "You are ",
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      _RoleBadge(role.role),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =========================================================================
// OVERVIEW
// =========================================================================

class _OverviewCard extends ConsumerWidget {
  final BusinessModel business;
  const _OverviewCard({required this.business});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(productProvider(business.id)).value;
    final sales = ref.watch(saleProvider(business.id)).value;
    final team = ref.watch(participantProvider(business.id)).value;
    final activeStaff = team?.where((p) => p.isActive).length;

    return _Card(
      child: Column(
        children: [
          _infoRow(
            Icons.calendar_today_outlined,
            "Created",
            _date.format(business.createdAt),
          ),
          _divider(),
          _infoRow(Icons.payments_outlined, "Currency", business.currency),
          _divider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                _stat("Products", products?.length),
                _stat("Sales", sales?.length),
                // +1 for the owner, who isn't in the staff list.
                _stat("Team", activeStaff == null ? null : activeStaff + 1),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider() => const Divider(height: 1, indent: 16, endIndent: 16);

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Colors.grey),
          const SizedBox(width: 12),
          Text(label, style: const TextStyle(color: Colors.grey)),
          const Spacer(),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _stat(String label, int? value) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value?.toString() ?? '–',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
        ],
      ),
    );
  }
}

// =========================================================================
// TEAM
// =========================================================================

class _TeamSection extends ConsumerWidget {
  final BusinessModel business;
  final UserBusinessPermissions role;
  const _TeamSection({required this.business, required this.role});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = ref.watch(participantProvider(business.id)).value ?? const [];
    final admins = staff.where((p) => p.isAdmin).toList();
    final salesmen = staff.where((p) => p.isSalesman).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: _SectionLabel("TEAM")),
            if (role.hasAdminPrivileges)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.manage_accounts_outlined, size: 18),
                  label: const Text("Manage"),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          ParticipantsManagementView(businessId: business.id),
                    ),
                  ),
                ),
              ),
          ],
        ),
        _Card(
          child: Column(
            children: [
              _MemberTile(userId: business.ownerId, role: 'owner'),
              _group("Admins", admins),
              _group("Salesmen", salesmen),
              if (staff.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Text(
                    "No staff added yet.",
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _group(String title, List<ParticipantModel> members) {
    if (members.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1, indent: 16, endIndent: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            "${title.toUpperCase()} (${members.length})",
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
              color: Colors.grey,
            ),
          ),
        ),
        for (final m in members)
          _MemberTile(userId: m.userId, role: m.role, participant: m),
      ],
    );
  }
}

class _MemberTile extends ConsumerWidget {
  final String userId;
  final String role;

  /// Null for the owner, who has no staff record.
  final ParticipantModel? participant;

  const _MemberTile({
    required this.userId,
    required this.role,
    this.participant,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(userProvider(userId)).value;
    final name = (user?.name.isNotEmpty ?? false) ? user!.name : 'Unknown user';
    final suspended = participant != null && !participant!.isActive;

    final details = <String>[
      if (user?.email.isNotEmpty ?? false) user!.email,
      if (participant != null)
        "Joined ${_date.format(participant!.assignedAt)}",
    ];

    return Opacity(
      opacity: suspended ? 0.55 : 1,
      child: ListTile(
        leading: AppNetworkImage(
          path: user?.profilePic,
          size: 42,
          isCircle: true,
          fallbackLetter: name[0],
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 8),
            _RoleBadge(role.toLowerCase()),
          ],
        ),
        subtitle: Text(
          [...details, if (suspended) 'Suspended'].join(' • '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ),
    );
  }
}

// =========================================================================
// PREFERENCES
// =========================================================================

class _PreferencesCard extends ConsumerWidget {
  final BusinessModel business;
  final bool canEdit;
  const _PreferencesCard({required this.business, required this.canEdit});

  Future<void> _save(WidgetRef ref, BusinessSettings settings) {
    return ref
        .read(businessProvider.notifier)
        .updateBusiness(business.copyWith(settings: settings));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = business.settings;

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _block(
            title: "Default category",
            subtitle: "Where new sales and new products start.",
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text("Inside")),
                ButtonSegment(value: true, label: Text("Theya")),
              ],
              selected: {s.defaultTheya},
              onSelectionChanged: canEdit
                  ? (v) => _save(ref, s.copyWith(defaultTheya: v.first))
                  : null,
            ),
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text(
              "Allow sales beyond stock",
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              s.allowOverStockSales
                  ? "Staff are warned but can still record the sale."
                  : "Sales that need more stock than is left are blocked.",
              style: const TextStyle(fontSize: 12),
            ),
            value: s.allowOverStockSales,
            onChanged: canEdit
                ? (v) => _save(ref, s.copyWith(allowOverStockSales: v))
                : null,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _block(
            title: "Dashboard opens on",
            subtitle: "The period shown when anyone opens this business.",
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                for (final p in dashboardPeriods)
                  ButtonSegment(value: p, label: Text(_periodLabels[p]!)),
              ],
              selected: {s.defaultDashboardPeriod},
              onSelectionChanged: canEdit
                  ? (v) =>
                        _save(ref, s.copyWith(defaultDashboardPeriod: v.first))
                  : null,
            ),
          ),
          if (!canEdit)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Row(
                children: [
                  Icon(Icons.lock_outline, size: 14, color: Colors.grey),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      "Only the owner or an admin can change these.",
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _block({
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: child),
        ],
      ),
    );
  }
}

// =========================================================================
// DANGER ZONE (owner only)
// =========================================================================

class _DangerZone extends ConsumerWidget {
  final BusinessModel business;
  const _DangerZone({required this.business});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _Card(
      child: ListTile(
        leading: const Icon(Icons.delete_sweep_rounded, color: Colors.red),
        title: const Text(
          "Delete business",
          style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
        ),
        subtitle: const Text(
          "Removes all products, sales, expenses and team members.",
          style: TextStyle(fontSize: 12),
        ),
        onTap: () => _confirm(context, ref),
      ),
    );
  }

  Future<void> _confirm(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text("Delete ${business.name}?"),
        content: const Text(
          "This permanently deletes the business with all its products, "
          "sales, expenses and team members, on every device. "
          "This can't be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("CANCEL"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("DELETE", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    // Grab the notifier first: this widget is gone once we navigate away.
    final notifier = ref.read(businessProvider.notifier);
    // Leave the settings and dashboard screens before the business goes.
    Navigator.of(context).popUntil((route) => route.isFirst);
    await notifier.deleteBusiness(business.id);
    AppToast.success("${business.name} deleted");
  }
}

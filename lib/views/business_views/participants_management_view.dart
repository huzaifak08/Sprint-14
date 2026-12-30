import 'dart:async';
import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/components/role_badge.dart';
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/services/participant_service.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/views/business_views/member_permissions_sheet.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';

class ParticipantsManagementView extends ConsumerStatefulWidget {
  final String businessId;
  const ParticipantsManagementView({super.key, required this.businessId});

  @override
  ConsumerState<ParticipantsManagementView> createState() =>
      _ParticipantsManagementViewState();
}

class _ParticipantsManagementViewState
    extends ConsumerState<ParticipantsManagementView> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final participantsAsync = ref.watch(participantProvider(widget.businessId));
    final access = ref.watch(businessAccessProvider(widget.businessId));
    final canInvite =
        access.can(Permission.teamInvite) && access.assignableRoles.isNotEmpty;

    final businessAsync = ref.watch(singleBusinessProvider(widget.businessId));
    final me = ref.watch(myUidProvider);

    // 3. 🔥 Read the ID out of the business data state to fetch the profile cleanly
    final AsyncValue<UserModel?> ownerAsync = businessAsync.when(
      data: (business) => ref.watch(userProfileProvider(business.ownerId)),
      loading: () => const AsyncLoading<UserModel?>(),
      error: (err, stack) => AsyncError<UserModel?>(err, stack),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "Team Workspace",
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: -0.5),
        ),
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        actions: [
          IconButton(
            icon: const Icon(Icons.sync_rounded),
            onPressed: () => ref
                .read(participantProvider(widget.businessId).notifier)
                .syncPendingParticipants(),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: participantsAsync.when(
        data: (staffList) {
          if (staffList.isEmpty) {
            return _buildEmptyState(theme);
          }

          final joined = staffList.where((p) => p.hasJoined);
          final managersCount = joined
              .where((p) => p.businessRole == BusinessRoles.manager)
              .length;
          final salesCount = joined
              .where((p) => p.businessRole == BusinessRoles.salesman)
              .length;

          return RefreshIndicator(
            onRefresh: () => ref
                .read(participantProvider(widget.businessId).notifier)
                .syncPendingParticipants(),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                const SizedBox(height: 8),
                _buildRosterMetricsCard(theme, 1, managersCount, salesCount),
                const SizedBox(height: 24),

                ownerAsync.maybeWhen(
                  data: (ownerUser) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 24),
                      child: ownerUser != null
                          ? _buildOwnerTile(
                              theme,
                              ownerUser,
                              // Only the phone app has chat.
                              onMessage: !isPhoneApp || ownerUser.uid == me
                                  ? null
                                  : () => _message(ownerUser.uid),
                            )
                          : SizedBox.shrink(),
                    );
                  },
                  // Renders a smooth shimmer skeleton or subtle box matching your layout while loading profile data over network paths
                  orElse: () => const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: CircularProgressIndicator(),
                    ),
                  ),
                ),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "ALL STAFF MEMBERS (${staffList.length})",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: theme.colorScheme.onSecondary.withValues(
                          alpha: 0.6,
                        ),
                        letterSpacing: 1.2,
                      ),
                    ),
                    if (staffList.any((p) => !p.isSynced))
                      Card(
                        color: theme.colorScheme.primary.withValues(alpha: 0.1),
                        elevation: 0,
                        shape: const StadiumBorder(),
                        margin: EdgeInsets.zero,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Text(
                            "CHANGES PENDING",
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: staffList.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    // 🔥 MODIFIED: Handled via high performance standalone Consumer components
                    final member = staffList[index];
                    return _StaffRosterTileItem(
                      participant: member,
                      // Only members ranked below you can be managed;
                      // invites by anyone who may invite into that role.
                      canManage: member.hasJoined
                          ? access.canManageMember(member.businessRole)
                          : access.can(Permission.teamInvite) &&
                                access.rank > (member.businessRole?.rank ?? 0),
                      canChangeRole: access.assignableRoles.length > 1,
                      canGrant:
                          member.hasJoined &&
                          access.canRevokeFrom(member.businessRole),
                      onAction: (action) =>
                          _handleMenuAction(action, member, access),
                      // Anyone who joined can be messaged (not yourself).
                      onMessage:
                          isPhoneApp && member.hasJoined && member.userId != me
                          ? () => _message(member.userId)
                          : null,
                    );
                  },
                ),
                const SizedBox(height: 100),
              ],
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, stack) =>
            Center(child: Text("Failed to load workplace parameters: $err")),
      ),
      floatingActionButton: !canInvite
          ? null
          : FloatingActionButton.extended(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text(
                "Add Staff",
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onPressed: () => _showInviteStaffSheet(context, access),
            ),
    );
  }

  /// --- 1. ROSTER SUMMARY ANALYTICS PANEL ---
  Widget _buildRosterMetricsCard(
    ThemeData theme,
    int owners,
    int managers,
    int sales,
  ) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: glassPanel(
        Theme.of(context),
        BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: theme.colorScheme.primary.withValues(alpha: 0.1),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: theme.brightness == Brightness.dark ? 0.3 : 0.04,
              ),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildSingleMetric(
            "Owners",
            owners.toString(),
            theme.colorScheme.primary,
          ),
          Container(
            width: 1,
            height: 40,
            color: theme.colorScheme.onSecondary.withValues(alpha: 0.1),
          ),
          _buildSingleMetric(
            BusinessRoles.manager.pluralLabel,
            managers.toString(),
            theme.colorScheme.tertiary,
          ),
          Container(
            width: 1,
            height: 40,
            color: theme.colorScheme.onSecondary.withValues(alpha: 0.1),
          ),
          _buildSingleMetric("Salesmen", sales.toString(), Colors.teal),
        ],
      ),
    );
  }

  Widget _buildSingleMetric(String title, String count, Color accentColor) {
    return Column(
      children: [
        Text(
          count,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w900,
            color: accentColor,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          title,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: Colors.grey,
          ),
        ),
      ],
    );
  }

  void _message(String userId) => openChatWith(
    context,
    ref,
    otherId: userId,
    businessId: widget.businessId,
  );

  Widget _buildOwnerTile(
    ThemeData theme,
    UserModel owner, {
    VoidCallback? onMessage,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        // Subtle background tint to denote premium status
        color: theme.colorScheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.15),
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          // Premium Profile Image Canvas with Double Border Details
          Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.4),
                width: 1.5,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: SizedBox(
                width: 44,
                height: 44,
                child: AppNetworkImage(
                  path: owner.profilePic,
                  size: 44,
                  fallbackLetter: owner.name.isNotEmpty
                      ? owner.name[0].toUpperCase()
                      : 'O',
                  isCircle: true,
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),

          // Owner Name and Role Typography
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  owner.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  "WORKSPACE OWNER",
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: theme.colorScheme.primary,
                    letterSpacing: 1.1,
                  ),
                ),
              ],
            ),
          ),

          if (onMessage != null) ...[
            MessageMemberButton(onPressed: onMessage),
            const SizedBox(width: 8),
          ],

          // Distinct Premium Badge
          Card(
            color: theme.colorScheme.primary,
            elevation: 0,
            shape: const StadiumBorder(),
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.verified_user_rounded,
                    size: 12,
                    color: theme.colorScheme.onPrimary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    "CREATOR",
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: theme.colorScheme.onPrimary,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// --- 2. OVERLAY SHEET: INVITE NEW STAFF ---
  void _showInviteStaffSheet(BuildContext context, BusinessAccess access) {
    showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetColor(Theme.of(context)),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _InviteSheet(
        businessId: widget.businessId,
        roles: access.assignableRoles,
      ),
    );
  }

  /// --- ACTIONS ROUTER ENGINE ---
  /// The server tells the member about every change, so nothing is sent
  /// from here.
  void _handleMenuAction(
    String action,
    ParticipantModel participant,
    BusinessAccess access,
  ) async {
    final notifier = ref.read(participantProvider(widget.businessId).notifier);

    // Pending or declined invites: withdraw, or ask again.
    if (action == 'withdraw') {
      try {
        await notifier.withdrawInvite(
          businessId: widget.businessId,
          userId: participant.userId,
        );
        AppToast.success(
          participant.isPending
              ? "Invite withdrawn."
              : "Removed from the list.",
        );
      } catch (e) {
        AppToast.error("Couldn't withdraw the invite. Check your connection.");
      }
      return;
    }
    if (action == 'reinvite') {
      try {
        final business = await ref.read(
          singleBusinessProvider(widget.businessId).future,
        );
        await notifier.inviteUser(
          businessId: widget.businessId,
          ownerId: business.ownerId,
          userId: participant.userId,
          role: participant.role,
        );
        AppToast.success("Invite sent again.");
      } catch (e) {
        AppToast.error(_errorText(e));
      }
      return;
    }

    if (action == 'grants') {
      showMemberPermissionsSheet(
        context,
        businessId: widget.businessId,
        userId: participant.userId,
      );
      return;
    }

    // The menu is only shown when allowed; re-check in case access changed.
    if (!access.canManageMember(participant.businessRole)) {
      AppToast.error("You can't manage this team member.");
      return;
    }
    if (action == 'toggle_status') {
      notifier.toggleStaffAccess(
        businessId: widget.businessId,
        userId: participant.userId,
        isActive: !participant.isActive,
      );
    } else if (action == 'remove') {
      notifier.removeStaff(
        businessId: widget.businessId,
        userId: participant.userId,
      );
    } else if (action == 'role') {
      _showRoleUpdateDialog(
        AppData.shared.navigatorKey.currentContext ?? context,
        participant,
        access.assignableRoles,
      );
    }
  }

  void _showRoleUpdateDialog(
    BuildContext context,
    ParticipantModel participant,
    List<BusinessRole> roles,
  ) {
    String roleSelection = participant.role;
    showAppDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(
          "Modify Status Group",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: DropdownButtonFormField<String>(
          initialValue: roleSelection,
          items: [
            for (final r in roles)
              DropdownMenuItem(value: r.id, child: Text(r.label)),
          ],
          onChanged: (val) => roleSelection = val!,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(
                AppData.shared.navigatorKey.currentContext ?? context,
              );
              ref
                  .read(participantProvider(widget.businessId).notifier)
                  .updateStaffRole(
                    businessId: widget.businessId,
                    userId: participant.userId,
                    newRole: roleSelection,
                  );
            },
            child: const Text("Save Privileges"),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.supervised_user_circle_outlined,
              size: 80,
              color: theme.colorScheme.primary.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            const Text(
              "Your Workspace is Lonely",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              "Add your team members to manage your store collaboratively.",
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}

/// --- 🔥 NEW PRODUCTION HIGH PERFORMANCE CUSTOMER ROSTER CONTAINER ITEM ---
class _StaffRosterTileItem extends ConsumerWidget {
  final ParticipantModel participant;
  final bool canManage;
  final bool canChangeRole;

  /// May give or take back this member's extra permissions.
  final bool canGrant;
  final ValueChanged<String> onAction;

  /// Opens a chat with this member; null hides the button.
  final VoidCallback? onMessage;

  const _StaffRosterTileItem({
    required this.participant,
    required this.canManage,
    required this.canChangeRole,
    required this.canGrant,
    required this.onAction,
    this.onMessage,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    // 🔥 Watch the other user's file cache/cloud state by passing their specific UID
    final userFileAsync = ref.watch(userProvider(participant.userId));

    final joined = participant.hasJoined;
    return Opacity(
      opacity: joined && participant.isActive ? 1.0 : 0.55,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: glassPanel(
          Theme.of(context),
          BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: !participant.isSynced
                  ? theme.colorScheme.primary.withValues(alpha: 0.3)
                  : theme.colorScheme.primary.withValues(alpha: 0.06),
            ),
          ),
        ),
        child: Row(
          children: [
            // Safe Cache Image Wrapper driven dynamically by loaded other user file data
            userFileAsync.when(
              data: (user) => AppNetworkImage(
                path: user?.profilePic,
                size: 46,
                isCircle: true,
                fallbackLetter: user?.name.isNotEmpty == true
                    ? user!.name[0]
                    : 'U',
              ),
              loading: () => const SizedBox(
                width: 46,
                height: 46,
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
              error: (_, _) => AppNetworkImage(
                path: null,
                size: 46,
                isCircle: true,
                fallbackLetter: participant.userId.isNotEmpty
                    ? participant.userId[0]
                    : 'U',
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Dynamic name loading wrapper with fallback string layout parameters
                  userFileAsync.when(
                    data: (user) => Text(
                      user?.name ?? "Unknown User",
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    loading: () => Text(
                      "Loading Profile...",
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 14,
                        color: theme.colorScheme.onSecondary.withValues(
                          alpha: 0.4,
                        ),
                      ),
                    ),
                    error: (_, _) => Text(
                      "UID: ${participant.userId.substring(0, 8)}...",
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      RoleBadge(participant.role),
                      if (participant.hasJoined &&
                          _activeExtras(participant) > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          "+${_activeExtras(participant)} EXTRA",
                          style: const TextStyle(
                            color: Colors.green,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                      if (_statusLabel(participant) case (
                        final String text,
                        final Color color,
                      )) ...[
                        const SizedBox(width: 6),
                        Text(
                          "• $text",
                          style: TextStyle(
                            color: color,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (onMessage != null) ...[
              const SizedBox(width: 8),
              MessageMemberButton(onPressed: onMessage!),
            ],
            if (canManage || canGrant)
              PopupMenuButton<String>(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                icon: Icon(
                  Icons.more_vert_rounded,
                  color: theme.colorScheme.onSecondary.withValues(alpha: 0.6),
                ),
                onSelected: onAction,
                itemBuilder: (context) => !joined
                    ? [
                        if (participant.isDeclined)
                          const PopupMenuItem(
                            value: 'reinvite',
                            child: LabelIcon(
                              icon: Icons.send_rounded,
                              text: "Invite Again",
                            ),
                          ),
                        PopupMenuItem(
                          value: 'withdraw',
                          child: LabelIcon(
                            icon: Icons.close_rounded,
                            text: participant.isPending
                                ? "Withdraw Invite"
                                : "Remove From List",
                            color: Colors.red,
                          ),
                        ),
                      ]
                    : [
                        if (canGrant)
                          const PopupMenuItem(
                            value: 'grants',
                            child: LabelIcon(
                              icon: Icons.add_moderator_outlined,
                              text: "Extra Permissions",
                            ),
                          ),
                        if (canManage && canChangeRole)
                          PopupMenuItem(
                            value: 'role',
                            child: LabelIcon(
                              icon: Icons.shield_outlined,
                              text: "Change Role",
                            ),
                          ),
                        if (canManage) ...[
                          PopupMenuItem(
                            value: 'toggle_status',
                            child: LabelIcon(
                              icon: participant.isActive
                                  ? Icons.lock_outline_rounded
                                  : Icons.lock_open_rounded,
                              text: participant.isActive
                                  ? "Suspend Access"
                                  : "Restore Access",
                            ),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'remove',
                            child: LabelIcon(
                              icon: Icons.person_remove_outlined,
                              text: "Offboard Staff",
                              color: Colors.red,
                            ),
                          ),
                        ],
                      ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Extra permissions of [p] still in effect.
int _activeExtras(ParticipantModel p) {
  final now = DateTime.now();
  return p.grants.values.where((g) => g.isActiveAt(now)).length;
}

/// Status shown next to a member's role, if any.
(String, Color)? _statusLabel(ParticipantModel p) {
  if (p.isPending) return ("INVITE PENDING", Colors.orange);
  if (p.isDeclined) return ("DECLINED", Colors.red);
  if (!p.isActive) return ("SUSPENDED", Colors.red);
  return null;
}

String _errorText(Object e) => e.toString().replaceFirst('Exception: ', '');

/// Invite by email. As the email is typed, the matching account's name and
/// photo appear, so the sender can see who they are inviting before sending.
class _InviteSheet extends ConsumerStatefulWidget {
  final String businessId;
  final List<BusinessRole> roles;

  const _InviteSheet({required this.businessId, required this.roles});

  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  static final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _email = TextEditingController();
  late String _role = widget.roles.last.id; // lowest role first
  Timer? _debounce;

  /// The email the current lookup is for, so late replies are ignored.
  String _lookedUp = '';
  bool _searching = false;
  UserModel? _found;
  bool _sending = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _email.dispose();
    super.dispose();
  }

  void _onEmailChanged(String value) {
    _debounce?.cancel();
    final email = value.trim().toLowerCase();
    setState(() {
      _found = null;
      _lookedUp = email;
      _searching = _emailPattern.hasMatch(email);
    });
    if (!_searching) return;
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      UserModel? user;
      try {
        user = await ParticipantService().findUserByEmail(email);
      } catch (_) {
        user = null;
      }
      if (!mounted || _lookedUp != email) return;
      setState(() {
        _found = user;
        _searching = false;
      });
    });
  }

  Future<void> _send() async {
    final user = _found;
    if (user == null) return;
    setState(() => _sending = true);
    try {
      final business = await ref.read(
        singleBusinessProvider(widget.businessId).future,
      );
      await ref
          .read(participantProvider(widget.businessId).notifier)
          .inviteUser(
            businessId: widget.businessId,
            ownerId: business.ownerId,
            userId: user.uid,
            role: _role,
          );
      if (!mounted) return;
      Navigator.pop(context);
      AppToast.success(
        "Invite sent to ${user.name.isNotEmpty ? user.name : user.email}.",
      );
    } catch (e) {
      if (mounted) setState(() => _sending = false);
      AppToast.error(_errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        left: 24,
        right: 24,
        top: 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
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
          const SizedBox(height: 24),
          const Text(
            "Invite to Team",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            "They'll get an invite to accept. Nothing is shared until they do.",
            style: TextStyle(color: Colors.grey[600], fontSize: 13),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _email,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            onChanged: _onEmailChanged,
            decoration: InputDecoration(
              labelText: "Email address",
              prefixIcon: const Icon(Icons.mail_outline_rounded),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 12),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            child: _buildPreview(theme),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _role,
            decoration: InputDecoration(
              labelText: "Role",
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            isExpanded: true,
            items: [
              for (final r in widget.roles)
                DropdownMenuItem(
                  value: r.id,
                  child: Text(
                    "${r.label} (${r.description})",
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => setState(() => _role = v!),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: theme.colorScheme.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _found == null || _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded),
              label: const Text(
                "Send Invite",
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreview(ThemeData theme) {
    if (_lookedUp.isEmpty) return const SizedBox(width: double.infinity);
    if (!_emailPattern.hasMatch(_lookedUp)) {
      return const SizedBox(width: double.infinity);
    }
    if (_searching) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Text("Looking up account...", style: TextStyle(fontSize: 13)),
          ],
        ),
      );
    }
    final user = _found;
    if (user == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(
          children: [
            Icon(Icons.person_search_outlined, color: Colors.orange),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                "No account uses this email. Ask them to sign up first.",
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }
    final name = user.name.isNotEmpty ? user.name : user.email;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          AppNetworkImage(
            path: user.profilePic,
            size: 44,
            isCircle: true,
            fallbackLetter: name.isNotEmpty ? name[0] : 'U',
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  user.email,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),
          const Icon(Icons.verified_user_outlined, color: Colors.green),
        ],
      ),
    );
  }
}

/// Helper UI Component for standardizing icons next to list text elements
class LabelIcon extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color? color;
  const LabelIcon({
    super.key,
    required this.icon,
    required this.text,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Text(
          text,
          style: TextStyle(color: color, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

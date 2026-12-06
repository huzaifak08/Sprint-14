import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/models/notification_model.dart';
import 'package:digital_munshi/notifications/notification_kinds.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/services/participant_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/providers/notification_provider/notification_provider.dart';

class NotificationsView extends ConsumerWidget {
  const NotificationsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final notificationsAsync = ref.watch(notificationProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "Notifications",
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: -0.5),
        ),
        centerTitle: false,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          // 🧹 Mark All As Read Shortcut Option
          notificationsAsync.when(
            data: (list) {
              final unreadExists = list.any((n) => !n.isRead);
              if (!unreadExists) return const SizedBox.shrink();

              return TextButton.icon(
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: const Text(
                  "Mark all read",
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                onPressed: () => _markAllAsRead(ref, list),
              );
            },
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: notificationsAsync.when(
        data: (notifications) {
          if (notifications.isEmpty) {
            return _buildEmptyState(theme);
          }

          return RefreshIndicator(
            onRefresh: () => ref
                .read(notificationProvider.notifier)
                .syncPendingNotifications(),
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              itemCount: notifications.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final notification = notifications[index];

                // 🔥 Slide-To-Delete Gestures Wrapped on Each Card Row Frame
                return Dismissible(
                  key: Key("notif_${notification.id}"),
                  direction: DismissDirection.endToStart,
                  background: _buildDismissibleBackground(theme),
                  onDismissed: (_) {
                    ref
                        .read(notificationProvider.notifier)
                        .deleteNotification(notification.id);
                    _showSnackBar(context, "Notification removed.");
                  },
                  child: _NotificationCardItem(notification: notification),
                );
              },
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) =>
            Center(child: Text("Failed to render notification files: $err")),
      ),
    );
  }

  /// --- MARK ALL AS READ BATCH RUNNER ---
  void _markAllAsRead(WidgetRef ref, List<NotificationModel> list) {
    final unreadItems = list.where((n) => !n.isRead);
    for (var item in unreadItems) {
      ref.read(notificationProvider.notifier).markAsRead(item.id);
    }
  }

  /// --- SLIDE TO REMOVE DECORATION LAYOUT ---
  Widget _buildDismissibleBackground(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
      ),
      alignment: Alignment.centerRight,
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "Delete",
            style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
          ),
          SizedBox(width: 8),
          Icon(Icons.delete_outline_rounded, color: Colors.red),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.notifications_none_rounded,
            size: 74,
            color: theme.colorScheme.primary.withValues(alpha: 0.25),
          ),
          const SizedBox(height: 16),
          const Text(
            "All Caught Up!",
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            "When alerts or updates arrive, they will log right here.",
            style: TextStyle(color: Colors.grey, fontSize: 13),
          ),
        ],
      ),
    );
  }

  void _showSnackBar(BuildContext context, String msg) {
    AppToast.success(msg);
  }
}

/// --- 🔥 SUB-WIDGET: SINGLE ALERTS ROW CARD ITEM ---
class _NotificationCardItem extends ConsumerWidget {
  final NotificationModel notification;
  const _NotificationCardItem({required this.notification});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    final kind = NotificationKind.of(notification.type);
    final leadingIcon = kind.icon;
    final iconColor = kind.color;

    return Container(
      decoration: glassPanel(
        Theme.of(context),
        BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: !notification.isRead
                ? theme.colorScheme.primary.withValues(alpha: 0.15)
                : theme.colorScheme.primary.withValues(alpha: 0.04),
            width: !notification.isRead ? 1.5 : 1,
          ),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => ref
              .read(notificationProvider.notifier)
              .handleNotificationClick(context, notification),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 🔔 Dynamic Context Lead Status Sphere Circle
                CircleAvatar(
                  radius: 22,
                  backgroundColor: iconColor.withValues(alpha: 0.08),
                  child: Icon(leadingIcon, color: iconColor, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              notification.title,
                              style: TextStyle(
                                fontWeight: !notification.isRead
                                    ? FontWeight.bold
                                    : FontWeight.w500,
                                fontSize: 14.5,
                                color: !notification.isRead
                                    ? theme.colorScheme.onSecondary
                                    : theme.colorScheme.onSecondary.withValues(
                                        alpha: 0.7,
                                      ),
                              ),
                            ),
                          ),
                          // 🔵 Unread Visual Indicator Pip Dot
                          if (!notification.isRead)
                            Container(
                              width: 8,
                              height: 8,
                              margin: const EdgeInsets.only(left: 8, top: 4),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        notification.body,
                        style: TextStyle(
                          fontSize: 13,
                          color: theme.colorScheme.onSecondary.withValues(
                            alpha: 0.6,
                          ),
                          height: 1.3,
                        ),
                      ),
                      if (notification.type == NotificationKind.invite)
                        _InviteActions(notification: notification),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _formatRelativeTime(notification.createdAt),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.grey,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (!notification.isSynced)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.cloud_off_rounded,
                                  size: 12,
                                  color: theme.colorScheme.primary.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  "Offline Saved",
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: theme.colorScheme.primary.withValues(
                                      alpha: 0.5,
                                    ),
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// --- LIGHTWEIGHT RELATIVE TIMESTAMP PARSER ---
  String _formatRelativeTime(DateTime dateTime) {
    final difference = DateTime.now().difference(dateTime);
    if (difference.inMinutes < 1) return "Just now";
    if (difference.inMinutes < 60) return "${difference.inMinutes}m ago";
    if (difference.inHours < 24) return "${difference.inHours}h ago";
    if (difference.inDays < 7) return "${difference.inDays}d ago";
    return "${dateTime.day}/${dateTime.month}/${dateTime.year}";
  }
}

/// Accept / Decline on a pending invite; afterwards, what became of it.
class _InviteActions extends ConsumerStatefulWidget {
  final NotificationModel notification;
  const _InviteActions({required this.notification});

  @override
  ConsumerState<_InviteActions> createState() => _InviteActionsState();
}

class _InviteActionsState extends ConsumerState<_InviteActions> {
  bool _busy = false;

  Future<void> _respond(bool accept) async {
    final n = widget.notification;
    final businessId = n.businessId;
    if (businessId == null || businessId.isEmpty) return;
    final notifier = ref.read(notificationProvider.notifier);
    setState(() => _busy = true);
    try {
      await ParticipantService().respondToInvite(
        businessId: businessId,
        userId: n.userId,
        accept: accept,
      );
      await notifier.setInviteState(
        n.id,
        accept ? InviteState.accepted : InviteState.declined,
      );
      if (accept) {
        // The new business appears in the list now that access exists.
        await ref.read(businessProvider.notifier).forceRefresh();
        AppToast.success(
          "You joined ${n.data['businessName'] ?? 'the business'}.",
        );
      } else {
        AppToast.success("Invite declined.");
      }
    } on FirebaseException catch (e) {
      // Withdrawn by the sender (gone) or already answered elsewhere.
      if (e.code == 'not-found' || e.code == 'permission-denied') {
        await notifier.setInviteState(n.id, InviteState.cancelled);
        AppToast.error("This invite is no longer available.");
      } else {
        AppToast.error("Couldn't answer the invite. Check your connection.");
      }
    } catch (_) {
      AppToast.error("Couldn't answer the invite. Check your connection.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.notification.data['status'] ?? InviteState.pending;
    if (status != InviteState.pending) {
      final (text, color, icon) = switch (status) {
        InviteState.accepted => (
          "Accepted",
          Colors.green,
          Icons.check_circle_outline,
        ),
        InviteState.declined => ("Declined", Colors.orange, Icons.block),
        _ => ("Withdrawn by sender", Colors.grey, Icons.remove_circle_outline),
      };
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : () => _respond(false),
              child: const Text("Decline"),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : () => _respond(true),
              child: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text("Accept"),
            ),
          ),
        ],
      ),
    );
  }
}

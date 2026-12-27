import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/notification_model.dart';
import 'package:digital_munshi/notifications/notification_kinds.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/notification_provider/notification_provider.dart';
import 'package:digital_munshi/services/participant_service.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';

/// Invites to teams that are waiting for an answer; nothing otherwise.
class WebInvites extends ConsumerWidget {
  /// Gets the ID of a business just joined.
  final ValueChanged<String> onJoined;
  const WebInvites({super.key, required this.onJoined});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = [
      for (final n
          in ref.watch(notificationProvider).value ??
              const <NotificationModel>[])
        if (n.type == NotificationKind.invite &&
            (n.businessId ?? '').isNotEmpty &&
            (n.data['status'] ?? InviteState.pending) == InviteState.pending)
          n,
    ];
    return Column(
      children: [
        for (final n in waiting)
          Padding(
            key: ValueKey(n.id),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: _Invite(notification: n, onJoined: onJoined),
          ),
      ],
    );
  }
}

class _Invite extends ConsumerStatefulWidget {
  final NotificationModel notification;
  final ValueChanged<String> onJoined;
  const _Invite({required this.notification, required this.onJoined});

  @override
  ConsumerState<_Invite> createState() => _InviteState();
}

class _InviteState extends ConsumerState<_Invite> {
  bool _busy = false;

  /// As on the phone's notifications page.
  Future<void> _answer(bool accept) async {
    final n = widget.notification;
    final onJoined = widget.onJoined;
    final notifications = ref.read(notificationProvider.notifier);
    final businesses = ref.read(businessProvider.notifier);
    setState(() => _busy = true);
    try {
      await ParticipantService().respondToInvite(
        businessId: n.businessId!,
        userId: n.userId,
        accept: accept,
      );
      await notifications.setInviteState(
        n.id,
        accept ? InviteState.accepted : InviteState.declined,
      );
      if (accept) {
        await businesses.forceRefresh();
        AppToast.success(
          'You joined ${n.data['businessName'] ?? 'the business'}.',
        );
        onJoined(n.businessId!);
      }
    } on FirebaseException catch (e) {
      if (e.code == 'not-found' || e.code == 'permission-denied') {
        await notifications.setInviteState(n.id, InviteState.cancelled);
        AppToast.error('This invite is no longer available.');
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
    return WebPanel(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Text(widget.notification.body),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy ? null : () => _answer(false),
                child: const Text('Decline'),
              ),
              FilledButton(
                onPressed: _busy ? null : () => _answer(true),
                child: const Text('Accept'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

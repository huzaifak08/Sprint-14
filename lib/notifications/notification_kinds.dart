import 'package:flutter/material.dart';

/// How the app shows each kind of notification. The server writes the text
/// (also used for pushes); this registry only adds the look, so a new kind
/// needs one entry here and one case in functions/src/teamEvents.js.
/// Kinds this app version doesn't know still show, with a plain bell.
class NotificationKind {
  final String type;
  final IconData icon;
  final Color color;

  const NotificationKind(this.type, this.icon, this.color);

  static const invite = 'team.invite';

  static const _all = [
    NotificationKind(invite, Icons.mail_outline_rounded, Colors.indigo),
    NotificationKind('team.inviteSent', Icons.send_rounded, Colors.blueGrey),
    NotificationKind(
      'team.inviteAccepted',
      Icons.how_to_reg_rounded,
      Colors.green,
    ),
    NotificationKind(
      'team.inviteDeclined',
      Icons.person_off_outlined,
      Colors.orange,
    ),
    NotificationKind(
      'team.roleChanged',
      Icons.shield_outlined,
      Colors.deepPurple,
    ),
    NotificationKind('team.suspended', Icons.lock_outline_rounded, Colors.red),
    NotificationKind('team.restored', Icons.lock_open_rounded, Colors.teal),
    NotificationKind(
      'team.permissionGranted',
      Icons.add_moderator_outlined,
      Colors.green,
    ),
    NotificationKind(
      'team.permissionRevoked',
      Icons.remove_moderator_outlined,
      Colors.orange,
    ),
    NotificationKind(
      'team.removed',
      Icons.person_remove_outlined,
      Colors.redAccent,
    ),
    NotificationKind(
      'team.memberLeft',
      Icons.logout_rounded,
      Colors.blueGrey,
    ),
    // Client projects (functions/src/projects.js).
    NotificationKind(
      'project.testingLastDayTomorrow',
      Icons.science_outlined,
      Colors.orange,
    ),
    NotificationKind(
      'project.applyForProduction',
      Icons.send_rounded,
      Colors.deepOrange,
    ),
    NotificationKind(
      'project.secondRelease',
      Icons.upload_rounded,
      Colors.blue,
    ),
    NotificationKind(
      'project.thirdRelease',
      Icons.upload_rounded,
      Colors.indigo,
    ),
    NotificationKind(
      'project.productionGranted',
      Icons.verified_outlined,
      Colors.green,
    ),
    NotificationKind(
      'project.iarcOverdue',
      Icons.hourglass_bottom_rounded,
      Colors.redAccent,
    ),
    NotificationKind(
      'project.iarcReceived',
      Icons.workspace_premium_outlined,
      Colors.teal,
    ),
  ];

  static const fallback = NotificationKind(
    '',
    Icons.notifications_none_rounded,
    Colors.grey,
  );

  static NotificationKind of(String type) =>
      _all.where((k) => k.type == type).firstOrNull ?? fallback;
}

/// State of an invite as shown on its notification (`data.status`), kept
/// current by the server.
abstract final class InviteState {
  static const pending = 'pending';
  static const accepted = 'accepted';
  static const declined = 'declined';
  static const cancelled = 'cancelled';
}

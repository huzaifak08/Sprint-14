import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/models/notification_model.dart';
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/notifications/notification_kinds.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> link([Map<String, dynamic> extra = const {}]) => {
    'id': 'b_u',
    'businessId': 'b',
    'userId': 'u',
    'role': 'salesman',
    'isActive': true,
    ...extra,
  };

  test('links without a status are accepted members', () {
    final p = ParticipantModel.fromMap(link());
    expect(p.status, MemberStatus.active);
    expect(p.hasJoined, isTrue);
  });

  test('pending and declined invites have not joined', () {
    final pending = ParticipantModel.fromMap(link({'status': 'invited'}));
    final declined = ParticipantModel.fromMap(link({'status': 'declined'}));
    expect((pending.isPending, pending.hasJoined), (true, false));
    expect((declined.isDeclined, declined.hasJoined), (true, false));
  });

  test('member status survives the local cache', () {
    final p = ParticipantModel.fromMap(
      link({'status': 'invited', 'invitedBy': 'owner'}),
    );
    final back = ParticipantModel.fromJsonDb(p.toJsonDb());
    expect(back.status, MemberStatus.invited);
    expect(back.invitedBy, 'owner');
  });

  test('notifications parse server timestamps and keep type + data', () {
    final at = DateTime(2026, 12, 4, 10);
    final n = NotificationModel.fromMap({
      'id': 'invite_b_u',
      'userId': 'u',
      'type': 'team.invite',
      'title': 'Invitation',
      'body': 'Join',
      'data': {'status': 'pending', 'businessName': 'Shop'},
      'createdAt': Timestamp.fromDate(at),
    });
    expect(n.createdAt, at);
    final back = NotificationModel.fromJsonDb(n.toJsonDb());
    expect(back.type, NotificationKind.invite);
    expect(back.data['businessName'], 'Shop');
  });

  test('users may only change read state', () {
    final n = NotificationModel(
      id: 'x',
      userId: 'u',
      title: 't',
      body: 'b',
      createdAt: DateTime(2026),
      isRead: true,
    );
    expect(n.toReadStateMap().keys, unorderedEquals(['isRead', 'readAt']));
  });

  test('unknown notification kinds fall back to a plain look', () {
    expect(NotificationKind.of('something.new'), NotificationKind.fallback);
    expect(NotificationKind.of('team.invite').type, 'team.invite');
  });
}

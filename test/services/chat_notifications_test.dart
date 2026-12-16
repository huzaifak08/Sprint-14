import 'dart:ui';

import 'package:digital_munshi/services/chat_notifications.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one notification per chat, the same id every time', () {
    final id = ChatNotifications.idFor('alice_bob');
    expect(ChatNotifications.idFor('alice_bob'), id);
    expect(ChatNotifications.idFor('alice_carol'), isNot(id));
    // Kept apart from the app's small ids, and from the backup's.
    expect(id, greaterThanOrEqualTo(0x40000000));
    expect(id, lessThan(0x60000000));
    expect(id, isNot(ChatNotifications.backupId));
  });

  test('a chat notification names its chat and message', () {
    final payload = ChatNotifications.payloadFor('a_b', 'm1');
    expect(ChatNotifications.targetOf(payload), (
      chatId: 'a_b',
      messageId: 'm1',
    ));
    expect(
      ChatNotifications.targetOf(ChatNotifications.payloadFor('a_b', null)),
      (chatId: 'a_b', messageId: null),
    );
    // Others aren't chat notifications.
    expect(ChatNotifications.targetOf('savings:e1'), isNull);
    expect(ChatNotifications.targetOf(null), isNull);
    expect(ChatNotifications.targetOf('chat:'), isNull);
  });

  test('lines: once each, in time order, the newest few', () {
    ChatNotificationLine line(String id, int at) =>
        (id: id, text: id, at: at, mine: false);
    var lines = <ChatNotificationLine>[];
    lines = ChatNotifications.withLine(lines, line('m2', 2));
    lines = ChatNotifications.withLine(lines, line('m1', 1));
    expect(lines.map((l) => l.id), ['m1', 'm2']);

    // The same push again: unchanged, so it isn't shown twice.
    final again = ChatNotifications.withLine(lines, line('m2', 2));
    expect(identical(again, lines), isTrue);

    for (var i = 3; i < 20; i++) {
      lines = ChatNotifications.withLine(lines, line('m$i', i));
    }
    expect(lines, hasLength(ChatNotifications.maxLines));
    expect(lines.last.id, 'm19');
  });

  test('with the app running, a reply goes through the app', () async {
    final sent = <(String, String, String)>[];
    ChatNotifications.takeReplies((chatId, id, text) async {
      sent.add((chatId, id, text));
      return true;
    });
    addTearDown(ChatNotifications.stopReplies);

    await ChatNotifications.reply('a_b', 'a', 'hello');
    expect(sent, hasLength(1));
    expect(sent.single.$1, 'a_b');
    expect(sent.single.$2, isNotEmpty);
    expect(sent.single.$3, 'hello');

    // Not a member of the chat: nothing is sent.
    await ChatNotifications.reply('b_c', 'a', 'hello');
    expect(sent, hasLength(1));
  });

  test(
    'with the app running, background pushes and buttons go to it',
    () async {
      expect(await ChatNotifications.pushToApp({'type': 'x'}), isFalse);

      final pushes = <Map<String, dynamic>>[];
      ChatNotifications.listenInApp(onPush: (data) async => pushes.add(data));
      expect(
        IsolateNameServer.lookupPortByName(ChatNotifications.appPortName),
        isNotNull,
      );

      expect(
        await ChatNotifications.pushToApp({
          'type': 'chat.message',
          'chatId': 'a_b',
        }),
        isTrue,
      );
      await pumpEventQueue();
      expect(pushes.single, {'type': 'chat.message', 'chatId': 'a_b'});

      // Taken by the app (not a chat button, so it does nothing with it).
      expect(
        await ChatNotifications.actionToApp(
          const NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotificationAction,
            actionId: 'other',
            payload: 'savings:e1',
          ),
        ),
        isTrue,
      );
    },
  );
}

import 'package:digital_munshi/services/chat_delivery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chat pushes, seen or silent, name the chat and the time', () {
    // FCM data values arrive as strings.
    for (final type in [ChatPushType.message, ChatPushType.delivery]) {
      expect(
        chatDeliveryOf({
          'type': type,
          'chatId': 'a_b',
          'messageId': 'm1',
          'createdAt': '1765706400000',
        }),
        (chatId: 'a_b', createdAt: 1765706400000),
      );
    }
  });

  test('other pushes, or ones missing a field, are left alone', () {
    expect(
      chatDeliveryOf({
        'type': 'team.invite',
        'chatId': 'a_b',
        'createdAt': '1',
      }),
      isNull,
    );
    expect(
      chatDeliveryOf({'type': ChatPushType.message, 'chatId': 'a_b'}),
      isNull,
    );
    expect(
      chatDeliveryOf({
        'type': ChatPushType.message,
        'chatId': 'a_b',
        'createdAt': '',
      }),
      isNull,
    );
    expect(
      chatDeliveryOf({'type': ChatPushType.delivery, 'createdAt': '5'}),
      isNull,
    );
  });
}

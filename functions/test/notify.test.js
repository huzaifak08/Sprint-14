const test = require('node:test');
const assert = require('node:assert');
const { chatPushMessage } = require('../src/notify');

test('chat pushes: data only on Android (the app draws them), an alert on iPhone', () => {
  const m = chatPushMessage({
    id: 'chat_a_b_m1',
    title: 'Sara',
    body: 'hi',
    data: { chatId: 'a_b', messageId: 'm1', senderId: 'a', createdAt: 1765706400000 },
    tag: 'chat_a_b',
  });
  // No system-drawn notification: it couldn't have Reply / Mark as read.
  assert.strictEqual(m.notification, undefined);
  assert.strictEqual(m.android.notification, undefined);
  assert.strictEqual(m.android.priority, 'high');
  // Everything the app needs to draw it, as strings.
  assert.deepStrictEqual(m.data, {
    chatId: 'a_b',
    messageId: 'm1',
    senderId: 'a',
    createdAt: '1765706400000',
    notificationId: 'chat_a_b_m1',
    type: 'chat.message',
    title: 'Sara',
    body: 'hi',
  });
  assert.deepStrictEqual(m.apns.payload.aps.alert, { title: 'Sara', body: 'hi' });
  assert.strictEqual(m.apns.payload.aps['content-available'], 1);
  assert.strictEqual(m.apns.payload.aps['thread-id'], 'chat_a_b');
});

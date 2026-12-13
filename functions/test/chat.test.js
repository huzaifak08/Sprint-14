const test = require('node:test');
const assert = require('node:assert');
const { previewOf, messageEffects, otherMember } = require('../src/chat');

const chat = (extra = {}) => ({ members: ['a', 'b'], lastMessage: null, ...extra });
const msg = (extra = {}) => ({ senderId: 'a', type: 'text', text: 'hello', ...extra });

test('previews: text, product, deleted and disappearing-message notes', () => {
  assert.strictEqual(previewOf(msg({ text: '  hi\n there ' })), 'hi there');
  assert.strictEqual(previewOf(msg({ type: 'product', text: '', product: { title: 'Shirt' } })), 'Shared Shirt');
  assert.strictEqual(previewOf(msg({ deletedAt: new Date() })), 'Message deleted');
  assert.strictEqual(
    previewOf(msg({ type: 'system', event: 'retention', days: 1 }), 'Sara'),
    'Sara set messages to disappear after 24 hours',
  );
  assert.strictEqual(previewOf(msg({ text: 'x'.repeat(200) })).length, 140);
});

test('a new message counts and pushes for the other person only', () => {
  const fx = messageEffects(chat(), 'm1', null, msg());
  assert.strictEqual(fx.countFor, 'b');
  assert.strictEqual(fx.pushTo, 'b');
  assert.strictEqual(fx.preview.id, 'm1');
  assert.strictEqual(otherMember(['a', 'b'], 'b'), 'a');
});

test('muted chats count but do not push; system notes do neither', () => {
  const muted = messageEffects(chat({ mutedBy: ['b'] }), 'm1', null, msg());
  assert.strictEqual(muted.countFor, 'b');
  assert.strictEqual(muted.pushTo, null);
  const note = messageEffects(chat(), 'm2', null, msg({ type: 'system', event: 'retention', days: 7 }));
  assert.strictEqual(note.countFor, null);
  assert.ok(note.preview);
});

test('clearing the chat leaves a note and resets unread counts', () => {
  const fx = messageEffects(chat(), 'c1', null, msg({ type: 'system', event: 'cleared', text: '' }), 'Sara');
  assert.strictEqual(fx.preview.text, 'Sara cleared the chat');
  assert.strictEqual(fx.resetUnread, true);
  assert.strictEqual(fx.countFor, null);
  assert.strictEqual(fx.pushTo, null);
});

test('a message the reader already read past is not counted or pushed', () => {
  const sent = new Date('2026-12-14T10:00:00Z');
  const read = chat({ readAt: { b: new Date('2026-12-14T10:00:01Z') } });
  const fx = messageEffects(read, 'm1', null, msg({ createdAt: sent }));
  assert.strictEqual(fx.countFor, null);
  assert.strictEqual(fx.pushTo, null);
  assert.ok(fx.preview);
  // Read before it was sent: counts as usual.
  const earlier = chat({ readAt: { b: new Date('2026-12-14T09:59:00Z') } });
  assert.strictEqual(messageEffects(earlier, 'm1', null, msg({ createdAt: sent })).countFor, 'b');
});

test('a retried trigger does not count twice', () => {
  const fx = messageEffects(chat({ lastMessage: { id: 'm1' } }), 'm1', null, msg());
  assert.strictEqual(fx.countFor, null);
  assert.strictEqual(fx.pushTo, null);
});

test('edits and deletes move the preview only for the latest message', () => {
  const latest = chat({ lastMessage: { id: 'm1' } });
  const edited = messageEffects(latest, 'm1', msg(), msg({ text: 'hello!' }));
  assert.strictEqual(edited.preview.text, 'hello!');
  assert.strictEqual(edited.countFor, null);
  const deleted = messageEffects(latest, 'm1', msg(), msg({ text: '', deletedAt: new Date() }));
  assert.strictEqual(deleted.preview.text, 'Message deleted');
  assert.strictEqual(messageEffects(latest, 'm0', msg(), msg({ text: 'x' })).preview, null);
  // Hidden for me only: nothing changes.
  assert.strictEqual(messageEffects(latest, 'm1', msg(), msg({ hiddenFor: ['b'] })).preview, null);
  // Expired by TTL.
  assert.strictEqual(messageEffects(latest, 'm1', msg(), null).preview, null);
});

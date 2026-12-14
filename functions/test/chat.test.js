const test = require('node:test');
const assert = require('node:assert');
const {
  previewOf, messageEffects, otherMember, fileToDelete, deleteOldChatFiles,
} = require('../src/chat');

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
  // Retried after a newer message took the preview: still counted once.
  const first = messageEffects(chat(), 'm1', null, msg());
  assert.deepStrictEqual(first.counted, ['m1']);
  const retried = messageEffects(chat({ counted: ['m1'], lastMessage: { id: 'm2' } }), 'm1', null, msg());
  assert.strictEqual(retried.countFor, null);
  assert.strictEqual(retried.pushTo, null);
  // The list stays short.
  const many = Array.from({ length: 20 }, (_, i) => `x${i}`);
  const more = messageEffects(chat({ counted: many }), 'm9', null, msg());
  assert.strictEqual(more.counted.length, 20);
  assert.strictEqual(more.counted.at(-1), 'm9');
});

test('an older message landing late keeps the newer preview', () => {
  const newer = chat({
    lastMessage: { id: 'm2' },
    lastMessageAt: new Date('2026-12-14T10:00:05Z'),
    previewFor: { b: {} },
  });
  const late = messageEffects(newer, 'm1', null, msg({ createdAt: new Date('2026-12-14T10:00:01Z') }));
  assert.strictEqual(late.preview, null);
  assert.strictEqual(late.clearPreviewFor, false);
  assert.strictEqual(late.countFor, 'b'); // still unread
  const next = messageEffects(newer, 'm3', null, msg({ createdAt: new Date('2026-12-14T10:00:09Z') }));
  assert.strictEqual(next.preview.id, 'm3');
  assert.strictEqual(next.clearPreviewFor, true);
});

test('previews carry expiry, time and the system event', () => {
  const at = new Date('2026-12-14T10:00:00Z');
  const exp = new Date('2026-12-15T10:00:00Z');
  const fx = messageEffects(chat(), 'm1', null, msg({ createdAt: at, expireAt: exp }));
  assert.strictEqual(fx.preview.at, at);
  assert.strictEqual(fx.preview.expireAt, exp);
  const note = messageEffects(chat(), 'n1', null, msg({ type: 'system', event: 'retention', days: 7 }));
  assert.strictEqual(note.preview.event, 'retention');
  assert.strictEqual(note.preview.days, 7);
});

test('hiding the latest message asks for that person\'s own preview', () => {
  const latest = chat({ lastMessage: { id: 'm2' } });
  const hid = messageEffects(latest, 'm2', msg(), msg({ hiddenFor: ['b'] }));
  assert.strictEqual(hid.preview, null);
  assert.deepStrictEqual(hid.refindFor, ['b']);
  // An older message: nobody's preview shows it.
  assert.deepStrictEqual(messageEffects(latest, 'm1', msg(), msg({ hiddenFor: ['b'] })).refindFor, []);
  // Hiding the message their own preview fell back to: find another.
  const own = chat({ lastMessage: { id: 'm2' }, previewFor: { b: { id: 'm1' } } });
  assert.deepStrictEqual(messageEffects(own, 'm1', msg(), msg({ hiddenFor: ['b'] })).refindFor, ['b']);
  // Editing the message someone's own preview shows rewrites it.
  const edited = messageEffects(own, 'm1', msg(), msg({ text: 'hello!' }));
  assert.strictEqual(edited.previewFor.b.text, 'hello!');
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

test('photos: preview text and when the file is deleted', () => {
  const img = (extra = {}) => msg({
    type: 'image', text: '',
    image: { path: 'chats/a_b/m1', url: 'u', width: 4, height: 3, thumb: '' }, ...extra,
  });
  assert.strictEqual(previewOf(img()), 'Photo');
  assert.strictEqual(previewOf(img({ text: ' look\nhere ' })), 'look here');
  // Disappeared or cleared, and deleted for everyone: the file goes.
  assert.strictEqual(fileToDelete('a_b', img(), null), 'chats/a_b/m1');
  assert.strictEqual(fileToDelete('a_b', img(), msg({ type: 'image', text: '', deletedAt: new Date() })), 'chats/a_b/m1');
  // Hidden for one person, or unchanged: it stays.
  assert.strictEqual(fileToDelete('a_b', img(), img({ hiddenFor: ['b'] })), null);
  // New message, other message types, or a path outside this chat.
  assert.strictEqual(fileToDelete('a_b', null, img()), null);
  assert.strictEqual(fileToDelete('a_b', msg(), null), null);
  assert.strictEqual(fileToDelete('x_y', img(), null), null);
});

test('old chat photos are swept, recent ones kept, across pages', async () => {
  const now = Date.parse('2026-12-14T00:00:00Z');
  const deleted = [];
  const file = (name, daysOld) => ({
    name,
    metadata: { timeCreated: new Date(now - daysOld * 86400e3).toISOString() },
    delete: async () => { deleted.push(name); },
  });
  const pages = [
    [[file('chats/a_b/old', 40), file('chats/a_b/new', 2)], { pageToken: 't' }],
    [[file('chats/c_d/edge', 31), file('chats/c_d/stale', 33)], null],
  ];
  const bucket = { getFiles: async () => pages.shift() };
  assert.strictEqual(await deleteOldChatFiles(bucket, now), 2);
  assert.deepStrictEqual(deleted, ['chats/a_b/old', 'chats/c_d/stale']);
});

test('videos: preview text and file clean-up', () => {
  const video = (extra = {}) => msg({
    type: 'video', text: '',
    video: { path: 'chats/a_b/m1', url: 'u', width: 960, height: 540, durationMs: 4200, poster: '' },
    ...extra,
  });
  assert.strictEqual(previewOf(video()), 'Video');
  assert.strictEqual(previewOf(video({ text: 'Unboxing' })), 'Unboxing');
  assert.strictEqual(fileToDelete('a_b', video(), null), 'chats/a_b/m1');
  assert.strictEqual(fileToDelete('a_b', video(), msg({ type: 'video', text: '', deletedAt: new Date() })), 'chats/a_b/m1');
  assert.strictEqual(fileToDelete('a_b', video(), video({ hiddenFor: ['a'] })), null);
});

test('documents: preview text and file clean-up', () => {
  const file = (extra = {}) => msg({
    type: 'file', text: '',
    file: { path: 'chats/a_b/d1', url: 'u', name: 'Invoice March.pdf', size: 1200 },
    ...extra,
  });
  assert.strictEqual(previewOf(file()), 'Invoice March.pdf');
  assert.strictEqual(fileToDelete('a_b', file(), null), 'chats/a_b/d1');
  assert.strictEqual(fileToDelete('a_b', file(), msg({ type: 'file', text: '', deletedAt: new Date() })), 'chats/a_b/d1');
});

test('voice notes: preview text and file clean-up', () => {
  const voice = (extra = {}) => msg({
    type: 'voice', text: '',
    voice: { path: 'chats/a_b/v1', url: 'u', durationMs: 72400, waveform: [1, 2] }, ...extra,
  });
  assert.strictEqual(previewOf(voice()), 'Voice message (1:12)');
  assert.strictEqual(fileToDelete('a_b', voice(), null), 'chats/a_b/v1');
  assert.strictEqual(fileToDelete('a_b', voice(), msg({ type: 'voice', text: '', deletedAt: new Date() })), 'chats/a_b/v1');
  // Marked as played: the file stays.
  assert.strictEqual(fileToDelete('a_b', voice(), voice({ playedAt: new Date() })), null);
});

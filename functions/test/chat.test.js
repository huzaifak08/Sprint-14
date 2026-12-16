const test = require('node:test');
const assert = require('node:assert');
const { Timestamp } = require('firebase-admin/firestore');
const {
  previewOf, messageEffects, otherMember, fileToDelete, deleteOldChatFiles,
  retentionOf, correctedExpiry, onMessageWritten,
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
  assert.strictEqual(
    previewOf(msg({ type: 'system', event: 'retention', days: 0 }), 'Sara'),
    'Sara turned off disappearing messages',
  );
  assert.strictEqual(previewOf(msg({ text: 'x'.repeat(200) })).length, 140);
});

test('a new message counts and pushes for the other person only', () => {
  const fx = messageEffects(chat(), 'm1', null, msg());
  assert.strictEqual(fx.countFor, 'b');
  assert.strictEqual(fx.pushTo, 'b');
  assert.strictEqual(fx.deliverTo, null, 'the push itself marks it delivered');
  assert.strictEqual(fx.preview.id, 'm1');
  assert.strictEqual(otherMember(['a', 'b'], 'b'), 'a');
});

test('muted chats count but do not push; system notes do neither', () => {
  const muted = messageEffects(chat({ mutedBy: ['b'] }), 'm1', null, msg());
  assert.strictEqual(muted.countFor, 'b');
  assert.strictEqual(muted.pushTo, null);
  // Still delivered (two ticks), by a push they don't see.
  assert.strictEqual(muted.deliverTo, 'b');
  const note = messageEffects(chat(), 'm2', null, msg({ type: 'system', event: 'retention', days: 7 }));
  assert.strictEqual(note.countFor, null);
  assert.strictEqual(note.deliverTo, null);
  assert.ok(note.preview);
});

test('sync markers: every new message is counted once, changedAt only moves up', () => {
  const t = (s) => new Date(`2026-12-14T10:00:0${s}Z`);
  const fx = messageEffects(chat(), 'm1', null, msg({ createdAt: t(1), updatedAt: t(1) }));
  assert.strictEqual(fx.newMessage, true);
  assert.strictEqual(fx.changedAt.getTime(), t(1).getTime());
  // System notes count towards messageCount too (phones ingest them).
  const note = messageEffects(chat(), 'n1', null, msg({ type: 'system', event: 'retention', days: 7 }));
  assert.strictEqual(note.newMessage, true);
  assert.deepStrictEqual(note.counted, ['n1']);
  // A retry doesn't count again.
  assert.strictEqual(messageEffects(chat({ counted: ['m1'] }), 'm1', null, msg()).newMessage, false);
  // An edit moves changedAt up; an older write doesn't move it back.
  const later = chat({ changedAt: t(5) });
  assert.strictEqual(messageEffects(later, 'm1', msg(), msg({ text: 'x', updatedAt: t(7) })).changedAt.getTime(), t(7).getTime());
  assert.strictEqual(messageEffects(later, 'm1', msg(), msg({ text: 'x', updatedAt: t(3) })).changedAt, null);
  assert.strictEqual(messageEffects(later, 'm1', msg(), msg({ text: 'x', updatedAt: t(7) })).newMessage, false);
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
  });
  const late = messageEffects(newer, 'm1', null, msg({ createdAt: new Date('2026-12-14T10:00:01Z') }));
  assert.strictEqual(late.preview, null);
  assert.strictEqual(late.countFor, 'b'); // still unread
  assert.strictEqual(late.newMessage, true);
  const next = messageEffects(newer, 'm3', null, msg({ createdAt: new Date('2026-12-14T10:00:09Z') }));
  assert.strictEqual(next.preview.id, 'm3');
});

test('previews carry when it disappears, time and the system event', () => {
  const at = new Date('2026-12-14T10:00:00Z');
  const exp = new Date('2026-12-15T10:00:00Z');
  const fx = messageEffects(chat(), 'm1', null, msg({ createdAt: at, expireAt: exp, disappearAt: exp }));
  assert.strictEqual(fx.preview.at, at);
  assert.strictEqual(fx.preview.expireAt, exp);
  // Disappearing messages Off: only the server lets it go.
  const kept = messageEffects(chat(), 'm2', null, msg({ createdAt: at, expireAt: exp }));
  assert.strictEqual(kept.preview.expireAt, undefined);
  const note = messageEffects(chat(), 'n1', null, msg({ type: 'system', event: 'retention', days: 7 }));
  assert.strictEqual(note.preview.event, 'retention');
  assert.strictEqual(note.preview.days, 7);
});

test('edits and deletes move the preview only for the latest message', () => {
  const latest = chat({ lastMessage: { id: 'm1' } });
  const edited = messageEffects(latest, 'm1', msg(), msg({ text: 'hello!' }));
  assert.strictEqual(edited.preview.text, 'hello!');
  assert.strictEqual(edited.countFor, null);
  const deleted = messageEffects(latest, 'm1', msg(), msg({ text: '', deletedAt: new Date() }));
  assert.strictEqual(deleted.preview.text, 'Message deleted');
  assert.strictEqual(messageEffects(latest, 'm0', msg(), msg({ text: 'x' })).preview, null);
  // Played: the text didn't change.
  assert.strictEqual(messageEffects(latest, 'm1', msg(), msg({ playedAt: new Date() })).preview, null);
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
  // Disappeared, and deleted for everyone: the file goes.
  assert.strictEqual(fileToDelete('a_b', img(), null), 'chats/a_b/m1');
  assert.strictEqual(fileToDelete('a_b', img(), msg({ type: 'image', text: '', deletedAt: new Date() })), 'chats/a_b/m1');
  // Unchanged: it stays.
  assert.strictEqual(fileToDelete('a_b', img(), img({ text: 'caption' })), null);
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
  assert.strictEqual(fileToDelete('a_b', video(), video({ text: 'x' })), null);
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

const DAY = 86400e3;
const T0 = Date.parse('2026-12-14T10:00:00Z');
const ts = (ms) => Timestamp.fromMillis(ms);

test('expiry: the sender\'s days, by the server\'s clock', () => {
  // A phone 3 days fast: sentAt and expireAt both run ahead; the days don't.
  const fast = { sentAt: ts(T0 + 3 * DAY), expireAt: ts(T0 + 33 * DAY), createdAt: ts(T0) };
  assert.strictEqual(retentionOf(fast), 30);
  assert.strictEqual(correctedExpiry(fast).toMillis(), T0 + 30 * DAY);
  // Days are snapped to the choices (a second of drift either way).
  assert.strictEqual(retentionOf({ sentAt: ts(T0), expireAt: ts(T0 + DAY - 1000) }), 1);
  assert.strictEqual(retentionOf({ sentAt: ts(T0), expireAt: ts(T0 + 7 * DAY + 1000) }), 7);
  assert.strictEqual(retentionOf({}), 30);
  // Already right: nothing to write. No server time yet: nothing either.
  assert.strictEqual(correctedExpiry({ sentAt: ts(T0), expireAt: ts(T0 + 7 * DAY), createdAt: ts(T0 + 300) }), null);
  assert.strictEqual(correctedExpiry({ sentAt: ts(T0), expireAt: ts(T0 + DAY) }), null);
});

/** Just enough Firestore for onMessageWritten: docs by path, transactions. */
function fakeDb(docs) {
  const writes = [];
  const ref = (path) => ({
    path,
    collection: (name) => ({ doc: (id) => ref(`${path}/${name}/${id}`) }),
    get: async () => snap(path),
  });
  const snap = (path) => ({
    exists: path in docs,
    data: () => docs[path],
    get: (f) => (docs[path] || {})[f],
  });
  return {
    writes,
    collection: (name) => ({ doc: (id) => ref(`${name}/${id}`) }),
    runTransaction: async (fn) => fn({
      get: async (r) => snap(r.path),
      update: (r, data) => writes.push([r.path, data]),
    }),
  };
}

test('a new message from a wrong clock is re-timed, and so is its preview', async () => {
  const m = {
    senderId: 'a', type: 'text', text: 'hi',
    sentAt: ts(T0 + 2 * DAY), expireAt: ts(T0 + 9 * DAY), disappearAt: ts(T0 + 9 * DAY),
    createdAt: ts(T0), updatedAt: ts(T0),
  };
  const pushes = [];
  const db = fakeDb({ 'chats/a_b': chat(), 'chats/a_b/messages/m1': m });
  await onMessageWritten(db, {
    chatId: 'a_b', messageId: 'm1', before: null, after: m,
    push: async (to, p) => pushes.push([to, p]),
  });
  const msgWrite = db.writes.find(([p]) => p === 'chats/a_b/messages/m1');
  assert.strictEqual(msgWrite[1].expireAt.toMillis(), T0 + 7 * DAY);
  assert.strictEqual(msgWrite[1].disappearAt.toMillis(), T0 + 7 * DAY);
  const chatWrite = db.writes.find(([p]) => p === 'chats/a_b');
  assert.strictEqual(chatWrite[1].lastMessage.expireAt.toMillis(), T0 + 7 * DAY);
  assert.strictEqual(chatWrite[1].changedAt.toMillis(), T0);
  assert.ok(chatWrite[1].messageCount);
  // The push tells the phone which message it has now received.
  assert.strictEqual(pushes[0][0], 'b');
  assert.strictEqual(pushes[0][1].data.createdAt, T0);

  // The rewrite comes back as an update: nothing more is written.
  const again = fakeDb({ 'chats/a_b': chat({ lastMessage: { id: 'm1' }, changedAt: ts(T0) }) });
  await onMessageWritten(again, {
    chatId: 'a_b', messageId: 'm1', before: m, after: { ...m, expireAt: ts(T0 + 7 * DAY) },
  });
  assert.deepStrictEqual(again.writes, []);

  // Disappearing Off: only the server's 30 days are re-timed.
  const off = { ...m, expireAt: ts(T0 + 32 * DAY) };
  delete off.disappearAt;
  const offDb = fakeDb({ 'chats/a_b': chat(), 'chats/a_b/messages/m1': off });
  await onMessageWritten(offDb, { chatId: 'a_b', messageId: 'm1', before: null, after: off });
  const offWrite = offDb.writes.find(([p]) => p === 'chats/a_b/messages/m1');
  assert.deepStrictEqual(Object.keys(offWrite[1]), ['expireAt']);
  assert.strictEqual(offWrite[1].expireAt.toMillis(), T0 + 30 * DAY);

  // Gone before the trigger ran: the message isn't recreated.
  const gone = fakeDb({ 'chats/a_b': chat() });
  await onMessageWritten(gone, { chatId: 'a_b', messageId: 'm1', before: null, after: m });
  assert.ok(!gone.writes.some(([p]) => p.includes('/messages/')));
});

test('a muted chat\'s message: no notification, a silent push to mark it delivered', async () => {
  const m = {
    senderId: 'a', type: 'text', text: 'hi',
    sentAt: ts(T0), expireAt: ts(T0 + 30 * DAY), createdAt: ts(T0), updatedAt: ts(T0),
  };
  const pushes = [];
  const silent = [];
  const db = fakeDb({ 'chats/a_b': chat({ mutedBy: ['b'] }), 'chats/a_b/messages/m1': m });
  await onMessageWritten(db, {
    chatId: 'a_b', messageId: 'm1', before: null, after: m,
    push: async (to, p) => pushes.push([to, p]),
    pushSilent: async (to, p) => silent.push([to, p]),
  });
  assert.deepStrictEqual(pushes, []);
  assert.strictEqual(silent.length, 1);
  assert.strictEqual(silent[0][0], 'b');
  assert.strictEqual(silent[0][1].kind, 'chat.delivery');
  assert.deepStrictEqual(silent[0][1].data, { chatId: 'a_b', messageId: 'm1', createdAt: T0 });

  // Not muted: the notification does it, no silent push.
  const loud = fakeDb({ 'chats/a_b': chat(), 'chats/a_b/messages/m1': m });
  const silent2 = [];
  await onMessageWritten(loud, {
    chatId: 'a_b', messageId: 'm1', before: null, after: m,
    push: async () => {},
    pushSilent: async (to, p) => silent2.push([to, p]),
  });
  assert.deepStrictEqual(silent2, []);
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

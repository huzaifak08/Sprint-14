// The call functions against the Firestore emulator (real transactions),
// with LiveKit and pushes faked. Run from functions/: npm run test:calls
// (needs Java 21+).
const test = require('node:test');
const { beforeEach } = require('node:test');
const assert = require('node:assert');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, Timestamp } = require('firebase-admin/firestore');
const calls = require('../src/calls/calls');
const { cleanUpChatsAfterLeaving } = require('../src/chat');
const { RING_TIMEOUT_MS, STALE_RING_MS, LOST_CHECK_AFTER_MS } = require('../src/calls/constants');

initializeApp({ projectId: 'demo-munshi' });
const db = getFirestore();

const T0 = Date.UTC(2026, 11, 16, 12, 0, 0);
let clock;
let pushes;
let rooms;
let queued;
let failRoom;

const deps = () => ({
  now: () => clock,
  push: async (uid, data) => { pushes.push({ uid, ...data }); },
  enqueueTimeout: async (callId) => { queued.push(callId); },
  livekit: {
    url: 'wss://test.livekit.cloud',
    token: async (uid, room) => `token:${uid}:${room}`,
    createRoom: async (name) => {
      if (failRoom) throw new Error('LiveKit down');
      rooms.add(name);
    },
    deleteRoom: async (name) => { rooms.delete(name); },
    roomExists: async (name) => rooms.has(name),
  },
});

async function clear() {
  for (const name of ['calls', 'callLocks', 'chats', 'users']) {
    await db.recursiveDelete(db.collection(name));
  }
}

async function seedChat(a, b, extra = {}) {
  const [x, y] = [a, b].sort();
  await db.doc(`chats/${x}_${y}`).set({
    members: [x, y], businessId: 'shop', createdBy: x, createdAt: Timestamp.now(),
    retentionDays: 0, ...extra,
  });
  return `${x}_${y}`;
}

beforeEach(async () => {
  clock = T0;
  pushes = [];
  rooms = new Set();
  queued = [];
  failRoom = false;
  await clear();
  for (const [uid, name] of [['a', 'Ali'], ['b', 'Bina'], ['c', 'Chand']]) {
    await db.doc(`users/${uid}`).set({ name });
  }
  await seedChat('a', 'b');
});

const get = async (path) => (await db.doc(path).get()).data();
const lock = async (uid) => (await db.doc(`callLocks/${uid}`).get()).data();
const entry = async (chatId, callId) => (await db.doc(`chats/${chatId}/messages/${callId}`).get()).data();
const of = (type) => pushes.filter((p) => p.type === type);
const rejects = (p, message) => assert.rejects(p, (e) => e.message === message || e.code === message);

test('start: rings the callee, locks both, queues the timeout, caller gets a token', async () => {
  const r = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  assert.strictEqual(r.state, 'ringing');
  assert.strictEqual(r.calleeId, 'b');
  assert.strictEqual(r.token, `token:a:${r.callId}`);
  assert.strictEqual(r.url, 'wss://test.livekit.cloud');
  assert.strictEqual(r.ringUntil, T0 + RING_TIMEOUT_MS);
  assert.ok(rooms.has(r.callId));
  assert.deepStrictEqual(queued, [r.callId]);
  const [ring] = of('call.ring');
  assert.strictEqual(ring.uid, 'b');
  assert.strictEqual(ring.callerName, 'Ali');
  assert.strictEqual(ring.chatId, 'a_b');
  const call = await get(`calls/${r.callId}`);
  assert.deepStrictEqual(call.members, ['a', 'b']);
  assert.strictEqual(call.type, 'audio');
  assert.strictEqual((await lock('a')).callId, r.callId);
  assert.strictEqual((await lock('b')).callId, r.callId);
});

test('start: needs a live chat the caller is in, and an audio call', async () => {
  await rejects(calls.startCall(db, deps(), 'c', { chatId: 'a_b' }), 'chat-closed');
  await rejects(calls.startCall(db, deps(), 'a', { chatId: 'a_c' }), 'chat-closed');
  await rejects(calls.startCall(db, deps(), 'a', { chatId: 'a_b', type: 'video' }), 'invalid-argument');
  await rejects(calls.startCall(db, deps(), 'a', {}), 'invalid-argument');
});

test('start: not while either has blocked the other', async () => {
  for (const by of ['a', 'b']) {
    await db.doc('chats/a_b').update({ blockedBy: [by] });
    await rejects(calls.startCall(db, deps(), 'a', { chatId: 'a_b' }), 'chat-closed');
  }
  await db.doc('chats/a_b').update({ blockedBy: [] });
  assert.strictEqual((await calls.startCall(db, deps(), 'a', { chatId: 'a_b' })).state, 'ringing');
});

test('answer, then hang up: a completed call with its talk time', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + 4000;
  const r = await calls.answerCall(db, deps(), 'b', { callId });
  assert.strictEqual(r.state, 'accepted');
  assert.strictEqual(r.token, `token:b:${callId}`);
  assert.strictEqual(of('call.stop')[0].state, 'accepted', "the callee's other phones stop ringing");
  // The other phone answering too is refused.
  await rejects(calls.answerCall(db, deps(), 'b', { callId }), 'already-answered');
  await rejects(calls.answerCall(db, deps(), 'a', { callId }), 'permission-denied');

  clock = T0 + 4000 + 192_000;
  await calls.endCall(db, deps(), 'b', { callId });
  const call = await get(`calls/${callId}`);
  assert.strictEqual(call.state, 'ended');
  assert.strictEqual(call.endReason, 'hangup');
  assert.strictEqual(call.durationMs, 192_000);
  assert.strictEqual(await lock('a'), undefined);
  assert.strictEqual(await lock('b'), undefined);
  assert.ok(!rooms.has(callId), 'room closed');
  const e = await entry('a_b', callId);
  assert.strictEqual(e.type, 'call');
  assert.strictEqual(e.senderId, 'a');
  assert.strictEqual(e.call.outcome, 'completed');
  assert.strictEqual(e.call.durationMs, 192_000);
  assert.strictEqual(of('call.missed').length, 0);
  // Hanging up again changes nothing.
  await calls.endCall(db, deps(), 'a', { callId });
  assert.strictEqual((await get(`calls/${callId}`)).durationMs, 192_000);
});

test('ringing: only the callee marks it, once, and only while it rings', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  assert.strictEqual((await get(`calls/${callId}`)).ringingAt, undefined);
  await rejects(calls.ringingCall(db, deps(), 'a', { callId }), 'call-not-found');
  await rejects(calls.ringingCall(db, deps(), 'b', {}), 'invalid-argument');
  clock += 1500;
  assert.deepStrictEqual(await calls.ringingCall(db, deps(), 'b', { callId }), { ok: true });
  assert.strictEqual((await get(`calls/${callId}`)).ringingAt.toMillis(), T0 + 1500);
  // Its other phone, later: unchanged.
  clock += 1000;
  assert.deepStrictEqual(await calls.ringingCall(db, deps(), 'b', { callId }), { ok: false });
  assert.strictEqual((await get(`calls/${callId}`)).ringingAt.toMillis(), T0 + 1500);
  await calls.declineCall(db, deps(), 'b', { callId });
  assert.deepStrictEqual(await calls.ringingCall(db, deps(), 'b', { callId }), { ok: false });
});

test('decline: the caller sees declined, no missed call', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  await rejects(calls.declineCall(db, deps(), 'a', { callId }), 'permission-denied');
  const r = await calls.declineCall(db, deps(), 'b', { callId });
  assert.strictEqual(r.state, 'declined');
  assert.strictEqual((await entry('a_b', callId)).call.outcome, 'declined');
  assert.strictEqual(of('call.stop').length, 1);
  assert.strictEqual(of('call.missed').length, 0);
  assert.strictEqual(await lock('b'), undefined);
});

test('cancel while ringing: the callee gets a missed call', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + 5000;
  const r = await calls.cancelCall(db, deps(), 'a', { callId });
  assert.strictEqual(r.state, 'cancelled');
  assert.strictEqual(of('call.stop')[0].uid, 'b');
  const [missed] = of('call.missed');
  assert.strictEqual(missed.uid, 'b');
  assert.strictEqual(missed.callerName, 'Ali');
  assert.strictEqual((await entry('a_b', callId)).call.outcome, 'cancelled');
});

test('timeout: nothing early; missed once the ring is over; the late answer is refused', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + 10_000;
  await calls.timeoutCall(db, deps(), callId);
  assert.strictEqual((await get(`calls/${callId}`)).state, 'ringing');
  clock = T0 + RING_TIMEOUT_MS;
  await calls.timeoutCall(db, deps(), callId);
  assert.strictEqual((await get(`calls/${callId}`)).state, 'missed');
  assert.strictEqual(of('call.missed').length, 1);
  assert.strictEqual((await entry('a_b', callId)).call.outcome, 'missed');
  await calls.timeoutCall(db, deps(), callId); // a retried task
  assert.strictEqual(of('call.missed').length, 1);
  await rejects(calls.answerCall(db, deps(), 'b', { callId }), 'call-missed');
});

test('an answer that comes after the ring (task late) makes it missed', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + RING_TIMEOUT_MS + 10_000;
  await rejects(calls.answerCall(db, deps(), 'b', { callId }), 'call-missed');
  assert.strictEqual((await get(`calls/${callId}`)).state, 'missed');
});

test('busy: the callee is in another call; they get a missed call', async () => {
  await seedChat('b', 'c');
  const first = await calls.startCall(db, deps(), 'c', { chatId: 'b_c' });
  await calls.answerCall(db, deps(), 'b', { callId: first.callId });
  pushes = [];
  const r = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  assert.strictEqual(r.state, 'busy');
  assert.strictEqual(r.busy, true);
  assert.strictEqual(r.token, undefined);
  assert.strictEqual((await entry('a_b', r.callId)).call.outcome, 'busy');
  assert.strictEqual(of('call.missed')[0].uid, 'b');
  assert.strictEqual((await lock('b')).callId, first.callId, 'their call is untouched');
  assert.strictEqual(await lock('a'), undefined);
});

test('the callee on a normal phone call answers busy for themselves', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  const r = await calls.declineCall(db, deps(), 'b', { callId, busy: true });
  assert.strictEqual(r.state, 'busy');
  assert.strictEqual(of('call.missed').length, 1);
});

test('both calling at once: the second joins the first call, answered', async () => {
  const first = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + 300;
  const second = await calls.startCall(db, deps(), 'b', { chatId: 'a_b' });
  assert.strictEqual(second.callId, first.callId);
  assert.strictEqual(second.state, 'accepted');
  assert.strictEqual(second.token, `token:b:${first.callId}`);
  assert.strictEqual(of('call.ring').length, 1, 'no second ring');
  assert.strictEqual(of('call.stop')[0].uid, 'b');
  assert.strictEqual((await get(`calls/${first.callId}`)).state, 'accepted');
});

test('calling again while it rings returns the same call; a third person is refused', async () => {
  await seedChat('a', 'c');
  const first = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  const again = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  assert.strictEqual(again.callId, first.callId);
  assert.strictEqual(of('call.ring').length, 1);
  await rejects(calls.startCall(db, deps(), 'a', { chatId: 'a_c' }), 'already-in-call');
});

test('a stale lock (a call the timeout never closed) does not make anyone busy', async () => {
  const old = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + RING_TIMEOUT_MS + STALE_RING_MS + 1;
  const r = await calls.startCall(db, deps(), 'b', { chatId: 'a_b' });
  assert.notStrictEqual(r.callId, old.callId);
  assert.strictEqual(r.state, 'ringing');
});

test('LiveKit down: the call fails quietly, nobody is left busy', async () => {
  failRoom = true;
  await rejects(calls.startCall(db, deps(), 'a', { chatId: 'a_b' }), 'call-failed');
  assert.strictEqual(of('call.ring').length, 0);
  assert.strictEqual(await lock('a'), undefined);
  assert.strictEqual(await lock('b'), undefined);
  const snap = await db.collection('calls').get();
  assert.strictEqual(snap.docs[0].get('state'), 'failed');
  assert.strictEqual((await db.collection('chats/a_b/messages').get()).size, 0, 'no chat entry');
});

test('webhook: a participant leaving ends the call; a late event changes nothing', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + 2000;
  await calls.answerCall(db, deps(), 'b', { callId });
  clock = T0 + 62_000;
  await calls.handleWebhook(db, deps(), {
    event: 'participant_left', room: { name: callId }, participant: { identity: 'a' },
  });
  const call = await get(`calls/${callId}`);
  assert.strictEqual(call.state, 'ended');
  assert.strictEqual(call.endReason, 'left');
  assert.strictEqual(call.durationMs, 60_000);
  clock = T0 + 90_000;
  await calls.handleWebhook(db, deps(), { event: 'room_finished', room: { name: callId } });
  assert.strictEqual((await get(`calls/${callId}`)).durationMs, 60_000);
  // Rooms that aren't calls are ignored.
  assert.strictEqual(await calls.handleWebhook(db, deps(), { event: 'room_finished', room: { name: 'nope' } }), null);
  assert.strictEqual(await calls.handleWebhook(db, deps(), { event: 'room_started' }), null);
});

test('leaving the business: the call in a chat about to be deleted ends', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  await calls.answerCall(db, deps(), 'b', { callId });
  await db.doc('businesses/shop').set({ ownerId: 'a' });
  // b no longer shares a business with a.
  await cleanUpChatsAfterLeaving(db, 'shop', 'b', {
    endCalls: (chatId, uid) => calls.endActiveCallOf(db, { ...deps(), livekit: null }, uid, {
      chatId, reason: 'chat-closed',
    }),
  }).catch((e) => {
    // Storage isn't emulated here; the chat itself is what matters.
    if (!/storage|bucket|credential|project/i.test(String(e))) throw e;
  });
  const call = await get(`calls/${callId}`);
  assert.strictEqual(call.state, 'ended');
  assert.strictEqual(call.endReason, 'chat-closed');
  assert.strictEqual(await lock('a'), undefined);
  await db.recursiveDelete(db.collection('businesses'));
});

test('account deleted: their call ends; a call in another chat is left alone', async () => {
  await seedChat('a', 'c');
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  assert.strictEqual(await calls.endActiveCallOf(db, deps(), 'a', { chatId: 'a_c' }), null);
  assert.strictEqual((await get(`calls/${callId}`)).state, 'ringing');
  await calls.endActiveCallOf(db, deps(), 'a', { reason: 'account-deleted' });
  assert.strictEqual((await get(`calls/${callId}`)).state, 'cancelled');
  assert.strictEqual(await calls.endActiveCallOf(db, deps(), 'a', {}), null, 'no call now');
});

test('sweep: stuck rings are missed, answered calls whose room is gone are ended', async () => {
  await seedChat('a', 'c');
  const stuck = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  clock = T0 + 1000;
  // An answered call between b and c whose room vanished.
  await seedChat('b', 'c');
  await db.doc('callLocks/b').delete();
  const lost = await calls.startCall(db, deps(), 'c', { chatId: 'b_c' });
  await calls.answerCall(db, deps(), 'b', { callId: lost.callId });
  rooms.delete(lost.callId);

  clock = T0 + 1000 + LOST_CHECK_AFTER_MS + RING_TIMEOUT_MS;
  const closed = await calls.sweepCalls(db, deps());
  assert.strictEqual(closed, 2);
  assert.strictEqual((await get(`calls/${stuck.callId}`)).state, 'missed');
  const l = await get(`calls/${lost.callId}`);
  assert.strictEqual(l.state, 'ended');
  assert.strictEqual(l.endReason, 'lost');
});

test('disappearing chat: the call entry disappears with it', async () => {
  await db.doc('chats/a_b').update({ retentionDays: 7 });
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  await calls.declineCall(db, deps(), 'b', { callId });
  const e = await entry('a_b', callId);
  assert.strictEqual(e.expireAt.toMillis(), T0 + 7 * 86400e3);
  assert.strictEqual(e.disappearAt.toMillis(), e.expireAt.toMillis());
});

test('a call ending after its chat was deleted leaves no chat behind', async () => {
  const { callId } = await calls.startCall(db, deps(), 'a', { chatId: 'a_b' });
  await db.recursiveDelete(db.doc('chats/a_b'));
  await calls.cancelCall(db, deps(), 'a', { callId });
  assert.strictEqual((await db.doc('chats/a_b').get()).exists, false);
  assert.strictEqual((await db.collection('chats/a_b/messages').get()).size, 0);
});

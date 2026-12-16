const test = require('node:test');
const assert = require('node:assert');
const {
  decide, isLive, durationOf, outcomeOf, callEntry, callPreview, clock,
} = require('../src/calls/callState');
const { RING_TIMEOUT_MS, ANSWER_GRACE_MS, STALE_RING_MS } = require('../src/calls/constants');
const { messageEffects, previewOf } = require('../src/chat');

const T0 = 1_800_000_000_000;
const call = (extra = {}) => ({
  chatId: 'a_b', callerId: 'a', calleeId: 'b', members: ['a', 'b'], type: 'audio',
  state: 'ringing', createdAt: T0, ringUntil: T0 + RING_TIMEOUT_MS, acceptedAt: null, ...extra,
});
const at = (ms) => ({ now: T0 + ms });
const by = (uid, ms = 1000) => ({ uid, now: T0 + ms });

test('answer: only the callee, only while ringing, a little grace after the ring', () => {
  assert.deepStrictEqual(decide(call(), 'answer', by('b')), { state: 'accepted', endReason: null });
  assert.strictEqual(decide(call(), 'answer', by('a')).error.code, 'permission-denied');
  assert.strictEqual(decide(call(), 'answer', by('x')).error.code, 'permission-denied');
  // Answered on the other phone already.
  assert.strictEqual(decide(call({ state: 'accepted' }), 'answer', by('b')).error.message, 'already-answered');
  assert.strictEqual(decide(call({ state: 'cancelled' }), 'answer', by('b')).error.message, 'call-cancelled');
  assert.strictEqual(decide(call(), 'answer', by('b', RING_TIMEOUT_MS + ANSWER_GRACE_MS)).state, 'accepted');
  const late = decide(call(), 'answer', by('b', RING_TIMEOUT_MS + ANSWER_GRACE_MS + 1));
  assert.strictEqual(late.state, 'missed', 'too late: missed');
  assert.strictEqual(late.error.message, 'call-missed', 'and the answer is refused');
});

test('decline and busy: the callee, while ringing; repeats do nothing', () => {
  assert.deepStrictEqual(decide(call(), 'decline', by('b')), { state: 'declined', endReason: 'declined' });
  assert.deepStrictEqual(decide(call(), 'busy', by('b')), { state: 'busy', endReason: 'busy' });
  assert.strictEqual(decide(call(), 'decline', by('a')).error.code, 'permission-denied');
  assert.ok(decide(call({ state: 'declined' }), 'decline', by('b')).noop);
});

test('cancel: the caller; once the ring is over it is missed', () => {
  assert.deepStrictEqual(decide(call(), 'cancel', by('a')), { state: 'cancelled', endReason: 'cancelled' });
  assert.strictEqual(decide(call(), 'cancel', by('b')).error.code, 'permission-denied');
  assert.strictEqual(decide(call(), 'cancel', by('a', RING_TIMEOUT_MS)).state, 'missed');
  assert.ok(decide(call({ state: 'accepted' }), 'cancel', by('a')).noop);
});

test('end: either person; ringing it cancels (caller) or declines (callee)', () => {
  const on = call({ state: 'accepted', acceptedAt: T0 + 5000 });
  assert.deepStrictEqual(decide(on, 'end', by('a')), { state: 'ended', endReason: 'hangup' });
  assert.deepStrictEqual(decide(on, 'end', by('b')), { state: 'ended', endReason: 'hangup' });
  assert.strictEqual(decide(on, 'end', by('x')).error.code, 'permission-denied');
  assert.strictEqual(decide(call(), 'end', by('a')).state, 'cancelled');
  assert.strictEqual(decide(call(), 'end', by('b')).state, 'declined');
  assert.ok(decide(call({ state: 'ended' }), 'end', by('a')).noop);
});

test('timeout: only a ringing call, not early', () => {
  assert.ok(decide(call(), 'timeout', at(10_000)).noop);
  assert.deepStrictEqual(decide(call(), 'timeout', at(RING_TIMEOUT_MS)), { state: 'missed', endReason: 'timeout' });
  assert.ok(decide(call({ state: 'accepted' }), 'timeout', at(RING_TIMEOUT_MS)).noop);
  assert.ok(decide(null, 'timeout', at(RING_TIMEOUT_MS)).noop, 'a deleted call is fine');
});

test('webhook: leaving ends an answered call; the caller leaving a ringing one stops it', () => {
  const on = call({ state: 'accepted' });
  assert.deepStrictEqual(decide(on, 'left', by('b')), { state: 'ended', endReason: 'left' });
  assert.strictEqual(decide(call(), 'left', by('a')).state, 'cancelled');
  assert.ok(decide(call(), 'left', by('b')).noop, 'the callee is not in the room yet');
  assert.ok(decide(on, 'left', by('x')).noop);
  assert.strictEqual(decide(on, 'roomFinished', at(1)).state, 'ended');
  assert.ok(decide(call({ state: 'ended' }), 'roomFinished', at(1)).noop, 'late webhook');
  assert.ok(decide(null, 'left', by('a')).noop, 'a room that is not a call');
});

test('sweep and close', () => {
  assert.ok(decide(call(), 'lost', at(RING_TIMEOUT_MS + 1)).noop, 'just rang out: the timeout task may still come');
  assert.strictEqual(decide(call(), 'lost', at(RING_TIMEOUT_MS + STALE_RING_MS + 1)).state, 'missed');
  assert.strictEqual(decide(call({ state: 'accepted' }), 'lost', at(1)).endReason, 'lost');
  assert.deepStrictEqual(decide(call(), 'close', { now: T0, reason: 'chat-closed' }),
    { state: 'cancelled', endReason: 'chat-closed' });
  assert.deepStrictEqual(decide(call({ state: 'accepted' }), 'close', { now: T0, reason: 'account-deleted' }),
    { state: 'ended', endReason: 'account-deleted' });
  assert.strictEqual(decide(call(), 'nonsense', by('a')).error.code, 'invalid-argument');
});

test('a call keeps people busy while live; a stuck ring stops counting', () => {
  assert.ok(isLive(call(), T0 + 1000));
  assert.ok(isLive(call({ state: 'accepted' }), T0 + 3600e3));
  assert.ok(!isLive(call(), T0 + RING_TIMEOUT_MS + STALE_RING_MS + 1));
  assert.ok(!isLive(call({ state: 'ended' }), T0));
  assert.ok(!isLive(null, T0));
});

test('duration, outcome and the chat entry', () => {
  assert.strictEqual(durationOf(call({ acceptedAt: T0 + 2000 }), T0 + 194_000), 192_000);
  assert.strictEqual(durationOf(call(), T0 + 10_000), 0);
  assert.strictEqual(outcomeOf('ended'), 'completed');
  assert.strictEqual(outcomeOf('missed'), 'missed');
  const entry = (retentionDays) => callEntry('c1', call(), {
    state: 'ended', durationMs: 192_000, retentionDays, now: T0, server: 'SERVER', at: (ms) => ms,
  });
  const plain = entry(0);
  assert.strictEqual(plain.type, 'call');
  assert.strictEqual(plain.senderId, 'a', 'shown from each side: the caller sent it');
  assert.deepStrictEqual(plain.call, {
    callId: 'c1', callType: 'audio', outcome: 'completed', durationMs: 192_000, startedAt: T0,
  });
  assert.strictEqual(plain.expireAt, T0 + 30 * 86400e3);
  assert.ok(!('disappearAt' in plain));
  const gone = entry(7);
  assert.strictEqual(gone.expireAt, T0 + 7 * 86400e3);
  assert.strictEqual(gone.disappearAt, gone.expireAt, 'follows disappearing messages');
});

test('call previews', () => {
  assert.strictEqual(clock(192_000), '3:12');
  assert.strictEqual(clock(3_725_000), '1:02:05');
  assert.strictEqual(callPreview({ outcome: 'completed', durationMs: 192_000 }), 'Voice call (3:12)');
  for (const outcome of ['missed', 'cancelled', 'busy']) {
    assert.strictEqual(callPreview({ outcome }), 'Missed voice call');
  }
  assert.strictEqual(callPreview({ outcome: 'declined' }), 'Declined voice call');
  assert.strictEqual(previewOf({ type: 'call', senderId: 'a', call: { outcome: 'missed' } }), 'Missed voice call');
});

test('call entries in the chat: a missed call counts as unread, none push', () => {
  const chat = { members: ['a', 'b'], lastMessage: null };
  const entry = (outcome) => ({
    senderId: 'a', type: 'call', text: '', call: { outcome, durationMs: 0 }, createdAt: new Date(T0),
  });
  const missed = messageEffects(chat, 'c1', null, entry('missed'));
  assert.strictEqual(missed.countFor, 'b', 'the callee');
  assert.strictEqual(missed.pushTo, null, 'the missed-call push covers it');
  assert.strictEqual(missed.deliverTo, null);
  assert.strictEqual(missed.newMessage, true, 'phones fetch it like any message');
  assert.strictEqual(missed.preview.text, 'Missed voice call');
  assert.strictEqual(messageEffects(chat, 'c2', null, entry('cancelled')).countFor, 'b');
  const done = messageEffects(chat, 'c3', null, entry('completed'));
  assert.strictEqual(done.countFor, null);
  assert.strictEqual(done.pushTo, null);
  const muted = messageEffects({ ...chat, mutedBy: ['b'] }, 'c4', null, entry('missed'));
  assert.strictEqual(muted.countFor, 'b');
  assert.strictEqual(muted.deliverTo, null);
});

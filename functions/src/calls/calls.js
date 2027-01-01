/**
 * 1:1 calls: calls/{callId} holds one call's state, written only here.
 * callLocks/{uid} -> { callId } marks who is in a call (busy checks, both
 * calling at once), also server-only. One call is one LiveKit room named
 * after its callId.
 *
 * Every handler takes [deps]:
 *   now()                      server clock, ms
 *   livekit                    ./livekit (or a fake); optional where noted
 *   push(uid, data, {ttlSeconds})  a data-only push to all of uid's devices
 *   enqueueTimeout(callId)     runs timeoutCall once the ring is over
 * so tests run them against the Firestore emulator without LiveKit or FCM.
 */
const { FieldValue, Timestamp } = require('firebase-admin/firestore');
const { HttpsError } = require('firebase-functions/v2/https');
const { logger } = require('firebase-functions/v2');
const {
  RING_TIMEOUT_MS, LOST_CHECK_AFTER_MS, CALL_DOC_DAYS, CALL_TYPES, STATE, PUSH,
} = require('./constants');
const {
  millisOf, isLive, isFinal, decide, durationOf, isMissedOutcome, outcomeOf, callEntry, ringEndOf,
} = require('./callState');

const callsOf = (db) => db.collection('calls');
const lockOf = (db, uid) => db.collection('callLocks').doc(uid);
const ts = (ms) => Timestamp.fromMillis(ms);

/** The other person in a two-person chat. */
const otherOf = (members, uid) => (members || []).find((m) => m !== uid) || null;

async function nameOf(db, uid) {
  const user = await db.collection('users').doc(uid).get();
  return (user.exists && (user.get('name') || user.get('email'))) || '';
}

/**
 * The writes that finish [call] with [state] inside transaction [tx]:
 * the call doc, the two locks (when they still point at it) and the chat
 * entry (when the chat still exists). Everything in [read] must have been
 * read in this transaction already.
 */
function finishIn(tx, db, callId, call, { state, endReason }, now, read) {
  const durationMs = durationOf(call, now);
  tx.update(callsOf(db).doc(callId), {
    state,
    endReason: endReason || null,
    endedAt: ts(now),
    durationMs,
    updatedAt: FieldValue.serverTimestamp(),
  });
  for (const lock of read.locks) {
    if (lock.exists && lock.get('callId') === callId) tx.delete(lock.ref);
  }
  if (read.chat.exists) {
    tx.set(read.chat.ref.collection('messages').doc(callId), callEntry(callId, call, {
      state,
      durationMs,
      retentionDays: read.chat.get('retentionDays') || 0,
      now,
      server: FieldValue.serverTimestamp(),
      at: ts,
    }));
  }
  return durationMs;
}

/** The chat and both locks: what [finishIn] needs read first. */
async function readForFinish(tx, db, call) {
  const [chat, a, b] = await Promise.all([
    tx.get(db.collection('chats').doc(call.chatId)),
    tx.get(lockOf(db, call.callerId)),
    tx.get(lockOf(db, call.calleeId)),
  ]);
  return { chat, locks: [a, b] };
}

/**
 * After a call changed: stop the callee's ringing, tell them about a missed
 * call, and close the room once it's over. Failures are logged; the call
 * doc (which the phones also watch) is already right.
 */
async function afterChange(db, deps, callId, before, after) {
  const jobs = [];
  if (before.state === STATE.ringing && after.state !== STATE.ringing) {
    jobs.push(deps.push(before.calleeId, { type: PUSH.stop, callId, state: after.state }, { ttlSeconds: 60 }));
  }
  if (isFinal(after.state) && isMissedOutcome(outcomeOf(after.state))) {
    jobs.push((async () => deps.push(before.calleeId, {
      type: PUSH.missed,
      callId,
      chatId: before.chatId,
      callerId: before.callerId,
      callerName: await nameOf(db, before.callerId),
      callType: before.type,
      at: millisOf(before.createdAt) || '',
    }, { ttlSeconds: 24 * 3600 }))());
  }
  if (isFinal(after.state) && deps.livekit) jobs.push(deps.livekit.deleteRoom(callId));
  const results = await Promise.allSettled(jobs);
  for (const r of results) {
    if (r.status === 'rejected') logger.warn('Call follow-up failed', { callId, error: String(r.reason) });
  }
}

/**
 * Applies [action] to call [callId] ([decide] says what it does). Returns
 * the call after it, or null when there's no such call. Throws an
 * HttpsError for a person's action that isn't allowed.
 */
async function applyAction(db, deps, callId, action, opts = {}) {
  if (typeof callId !== 'string' || !callId || callId.includes('/')) {
    if (opts.uid) throw new HttpsError('invalid-argument', 'callId is required.');
    return null;
  }
  const ref = callsOf(db).doc(callId);
  const now = deps.now();
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const call = snap.exists ? snap.data() : null;
    const d = decide(call, action, { ...opts, now });
    if (d.noop || !d.state) return { call, d, after: call };
    let after;
    if (isFinal(d.state)) {
      const read = await readForFinish(tx, db, call);
      const durationMs = finishIn(tx, db, callId, call, d, now, read);
      after = { ...call, state: d.state, endReason: d.endReason || null, durationMs };
    } else {
      tx.update(ref, { state: d.state, acceptedAt: ts(now), updatedAt: FieldValue.serverTimestamp() });
      after = { ...call, state: d.state, acceptedAt: ts(now) };
    }
    return { call, d, after, changed: true };
  });
  if (result.changed) await afterChange(db, deps, callId, result.call, result.after);
  if (result.d.error) throw new HttpsError(result.d.error.code, result.d.error.message);
  return result.after;
}

/** What a phone needs to join the call's room. */
async function joinInfo(db, deps, callId, call, uid) {
  return {
    url: deps.livekit.url,
    token: await deps.livekit.token(uid, callId, { name: await nameOf(db, uid), callType: call.type }),
  };
}

/** What the app gets back about a call. */
function summary(callId, call) {
  return {
    callId,
    chatId: call.chatId,
    callerId: call.callerId,
    calleeId: call.calleeId,
    type: call.type,
    state: call.state,
    ringUntil: ringEndOf(call),
  };
}

/**
 * [uid] calls the other person in chat [chatId]. Returns the call and, if
 * [uid] is to join now, a token:
 *  - ringing: a new call (the callee's phones ring; it's missed after
 *    RING_TIMEOUT_MS);
 *  - accepted: the other person was calling [uid] at the same moment, so
 *    this answers their call instead;
 *  - busy: the other person is in another call (they get a missed call).
 * Calling the same person again while it still rings returns that call.
 */
async function startCall(db, deps, uid, { chatId, type = 'audio' } = {}) {
  if (typeof chatId !== 'string' || !chatId || chatId.includes('/')) {
    throw new HttpsError('invalid-argument', 'chatId is required.');
  }
  if (!CALL_TYPES.includes(type)) throw new HttpsError('invalid-argument', `Unsupported call type ${type}.`);
  const now = deps.now();
  const newRef = callsOf(db).doc();

  const plan = await db.runTransaction(async (tx) => {
    const chat = await tx.get(db.collection('chats').doc(chatId));
    // The server deletes a chat when the two no longer share a business:
    // an archived chat can't call.
    if (!chat.exists || !(chat.get('members') || []).includes(uid)) {
      throw new HttpsError('failed-precondition', 'chat-closed');
    }
    const callee = otherOf(chat.get('members'), uid);
    if (!callee) throw new HttpsError('failed-precondition', 'chat-closed');
    // One of the two has blocked the other.
    if ((chat.get('blockedBy') || []).length) throw new HttpsError('failed-precondition', 'chat-closed');

    const [myLock, theirLock] = await Promise.all([tx.get(lockOf(db, uid)), tx.get(lockOf(db, callee))]);
    const callOfLock = async (lock) => {
      if (!lock.exists) return null;
      const s = await tx.get(callsOf(db).doc(lock.get('callId')));
      return s.exists ? { id: s.id, ...s.data() } : null;
    };
    const mine = await callOfLock(myLock);
    const theirs = theirLock.exists && myLock.exists && theirLock.get('callId') === myLock.get('callId')
      ? mine : await callOfLock(theirLock);

    if (mine && isLive(mine, now)) {
      const same = mine.chatId === chatId;
      // Both calling at once: they're ringing me, so I answer theirs.
      if (same && mine.state === STATE.ringing && mine.callerId === callee) {
        tx.update(callsOf(db).doc(mine.id), {
          state: STATE.accepted, acceptedAt: ts(now), updatedAt: FieldValue.serverTimestamp(),
        });
        return { mode: 'crossed', callId: mine.id, call: { ...mine, state: STATE.accepted } };
      }
      // A second tap while my call to them still rings (or is on).
      if (same && mine.callerId === uid) return { mode: 'existing', callId: mine.id, call: mine };
      throw new HttpsError('failed-precondition', 'already-in-call');
    }

    const call = {
      chatId,
      members: [uid, callee],
      callerId: uid,
      calleeId: callee,
      type,
      state: STATE.ringing,
      createdAt: ts(now),
      ringUntil: ts(now + RING_TIMEOUT_MS),
      acceptedAt: null,
      endedAt: null,
      endReason: null,
      durationMs: 0,
      updatedAt: FieldValue.serverTimestamp(),
      expireAt: ts(now + CALL_DOC_DAYS * 86400e3),
    };

    if (theirs && isLive(theirs, now)) {
      // They're on another call: it ends at once, as busy.
      const read = await readForFinish(tx, db, call);
      tx.set(newRef, call);
      finishIn(tx, db, newRef.id, call, { state: STATE.busy, endReason: 'busy' }, now, read);
      return { mode: 'busy', callId: newRef.id, call: { ...call, state: STATE.busy } };
    }

    tx.set(newRef, call);
    tx.set(lockOf(db, uid), { callId: newRef.id, at: ts(now) });
    tx.set(lockOf(db, callee), { callId: newRef.id, at: ts(now) });
    return { mode: 'ringing', callId: newRef.id, call };
  });

  const { callId, call } = plan;
  if (plan.mode === 'busy') {
    await afterChange(db, deps, callId, { ...call, state: STATE.ringing }, call);
    return { ...summary(callId, call), busy: true };
  }
  if (plan.mode === 'crossed') {
    // My phones were ringing for their call: stop them (this one joins).
    await afterChange(db, deps, callId, { ...call, state: STATE.ringing }, call);
    return { ...summary(callId, call), ...await joinInfo(db, deps, callId, call, uid) };
  }
  if (plan.mode === 'existing') {
    return { ...summary(callId, call), ...await joinInfo(db, deps, callId, call, uid) };
  }

  // A new call: its room, the caller's token, the ring and its timeout.
  try {
    await deps.livekit.createRoom(callId);
  } catch (e) {
    logger.error('Call room not created', { callId, error: String(e) });
    await failCall(db, callId, call, deps.now()).catch(() => {});
    throw new HttpsError('unavailable', 'call-failed');
  }
  const [join] = await Promise.all([
    joinInfo(db, deps, callId, call, uid),
    (async () => deps.push(call.calleeId, {
      type: PUSH.ring,
      callId,
      chatId,
      callerId: uid,
      callerName: await nameOf(db, uid),
      callType: type,
      ringUntil: millisOf(call.ringUntil),
    }, { ttlSeconds: Math.ceil(RING_TIMEOUT_MS / 1000) }))()
      .catch((e) => logger.warn('Ring push failed', { callId, error: String(e) })),
    Promise.resolve(deps.enqueueTimeout(callId))
      .catch((e) => logger.error('Call timeout not queued', { callId, error: String(e) })),
  ]);
  return { ...summary(callId, call), ...join };
}

/**
 * A call that never got going (its room couldn't be made): failed, with no
 * chat entry and no missed call; it rang nowhere yet.
 */
async function failCall(db, callId, call, now) {
  await db.runTransaction(async (tx) => {
    const locks = await Promise.all([tx.get(lockOf(db, call.callerId)), tx.get(lockOf(db, call.calleeId))]);
    for (const lock of locks) {
      if (lock.exists && lock.get('callId') === callId) tx.delete(lock.ref);
    }
    tx.update(callsOf(db).doc(callId), {
      state: STATE.failed, endReason: 'room-failed', endedAt: ts(now), updatedAt: FieldValue.serverTimestamp(),
    });
  });
}

/** The callee answers on one of their phones; returns its token. */
async function answerCall(db, deps, uid, { callId } = {}) {
  const call = await applyAction(db, deps, callId, 'answer', { uid });
  return { ...summary(callId, call), ...await joinInfo(db, deps, callId, call, uid) };
}

/** The callee declines ([busy]: their phone was on a normal call). */
async function declineCall(db, deps, uid, { callId, busy = false } = {}) {
  return summary(callId, await applyAction(db, deps, callId, busy ? 'busy' : 'decline', { uid }));
}

/**
 * The callee's phone got the ring (the caller's screen turns from
 * "Calling…" to "Ringing…"). Only the callee, only while it rings, once.
 */
async function ringingCall(db, deps, uid, { callId } = {}) {
  if (typeof callId !== 'string' || !callId || callId.includes('/')) {
    throw new HttpsError('invalid-argument', 'callId is required.');
  }
  const ref = callsOf(db).doc(callId);
  const now = deps.now();
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const call = snap.exists ? snap.data() : null;
    if (!call || call.calleeId !== uid) throw new HttpsError('not-found', 'call-not-found');
    if (call.state !== STATE.ringing || call.ringingAt) return { ok: false };
    tx.update(ref, { ringingAt: ts(now), updatedAt: FieldValue.serverTimestamp() });
    return { ok: true };
  });
}

/** The caller hangs up before it's answered. */
async function cancelCall(db, deps, uid, { callId } = {}) {
  return summary(callId, await applyAction(db, deps, callId, 'cancel', { uid }));
}

/** Either person hangs up (or stops a ringing call). */
async function endCall(db, deps, uid, { callId } = {}) {
  return summary(callId, await applyAction(db, deps, callId, 'end', { uid }));
}

/** The ring is over: a call nobody answered is missed. */
function timeoutCall(db, deps, callId) {
  return applyAction(db, deps, callId, 'timeout');
}

/**
 * A LiveKit webhook event (already verified): someone left the room, or
 * the room closed. A phone that died, lost its network or was killed still
 * ends its call this way.
 */
async function handleWebhook(db, deps, event) {
  const callId = event && event.room && event.room.name;
  if (!callId) return null;
  if (event.event === 'participant_left') {
    return applyAction(db, deps, callId, 'left', { uid: event.participant && event.participant.identity });
  }
  if (event.event === 'room_finished') return applyAction(db, deps, callId, 'roomFinished');
  return null;
}

/**
 * Ends [uid]'s current call, if any ([chatId]: only a call in that chat),
 * because its chat closed or the account is going. No LiveKit needed: the
 * phones leave when they see the call end.
 */
async function endActiveCallOf(db, deps, uid, { chatId = null, reason } = {}) {
  const lock = await lockOf(db, uid).get();
  if (!lock.exists) return null;
  const callId = lock.get('callId');
  if (chatId) {
    const call = await callsOf(db).doc(callId).get();
    if (!call.exists || call.get('chatId') !== chatId) return null;
  }
  return applyAction(db, deps, callId, 'close', { reason });
}

/**
 * Safety net, every few minutes: calls still ringing well past their ring
 * (the timeout task failed) are missed; answered calls whose room is gone
 * (a webhook lost) are ended.
 */
async function sweepCalls(db, deps) {
  const now = deps.now();
  const snap = await callsOf(db).where('state', 'in', [STATE.ringing, STATE.accepted]).limit(200).get();
  let closed = 0;
  for (const doc of snap.docs) {
    const call = doc.data();
    try {
      if (call.state === STATE.ringing) {
        // decide() leaves a call that is only just past its ring alone.
        const after = await applyAction(db, deps, doc.id, 'lost');
        if (after && after.state !== STATE.ringing) closed++;
        continue;
      }
      const since = millisOf(call.acceptedAt) || 0;
      if (now - since < LOST_CHECK_AFTER_MS || !deps.livekit) continue;
      if (!await deps.livekit.roomExists(doc.id)) {
        await applyAction(db, deps, doc.id, 'lost');
        closed++;
      }
    } catch (e) {
      logger.warn('Call sweep failed for a call', { callId: doc.id, error: String(e) });
    }
  }
  return closed;
}

module.exports = {
  startCall,
  answerCall,
  declineCall,
  ringingCall,
  cancelCall,
  endCall,
  timeoutCall,
  handleWebhook,
  endActiveCallOf,
  sweepCalls,
  applyAction,
};

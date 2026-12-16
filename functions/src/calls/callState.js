/**
 * The call state machine and the chat entry a finished call leaves. Pure:
 * no Firestore, no LiveKit, so every transition is unit-tested.
 */
const {
  RING_TIMEOUT_MS, ANSWER_GRACE_MS, STALE_RING_MS, STATE,
} = require('./constants');

const ACTIVE = new Set([STATE.ringing, STATE.accepted]);

/** Calls the missed-call notification and unread count are for. */
const MISSED_OUTCOMES = new Set([STATE.missed, STATE.cancelled, STATE.busy]);

/** Milliseconds of a Firestore Timestamp, Date or number (else null). */
function millisOf(t) {
  if (t == null) return null;
  if (typeof t.toMillis === 'function') return t.toMillis();
  if (t instanceof Date) return t.getTime();
  return typeof t === 'number' ? t : null;
}

function isActive(call) {
  return !!call && ACTIVE.has(call.state);
}

function isFinal(state) {
  return !ACTIVE.has(state);
}

/** When the ring ends (its ringUntil, else createdAt + the timeout). */
function ringEndOf(call) {
  const until = millisOf(call.ringUntil);
  if (until != null) return until;
  const created = millisOf(call.createdAt);
  return created == null ? 0 : created + RING_TIMEOUT_MS;
}

/**
 * Still holding its two people: accepted, or ringing and not long past its
 * ring (a call the timeout task missed doesn't keep anyone busy).
 */
function isLive(call, now) {
  if (!isActive(call)) return false;
  if (call.state === STATE.accepted) return true;
  return now <= ringEndOf(call) + STALE_RING_MS;
}

const noop = { noop: true };
const refuse = (code, message) => ({ error: { code, message } });

/** The caller stops a ringing call: cancelled, or missed once it rang out. */
function stopRinging(call, now, endReason) {
  return now >= ringEndOf(call)
    ? { state: STATE.missed, endReason: 'timeout' }
    : { state: STATE.cancelled, endReason };
}

/**
 * What [action] does to [call]. People's actions ([uid] set): answer,
 * decline, busy, cancel, end. The server's: timeout, left (LiveKit: [uid]
 * left the room), roomFinished, lost (the sweep), close ([reason]: a chat
 * closed or an account deleted).
 *
 * Returns { state, endReason } for a change, { noop: true } when there is
 * nothing to do (a retry, a late webhook), or { error } for a person's
 * action that isn't allowed. An answer that came too late returns both a
 * change (missed) and an error.
 */
function decide(call, action, { uid = null, now, reason = null } = {}) {
  if (!call) return action === 'timeout' || action === 'left' || action === 'roomFinished'
    || action === 'lost' || action === 'close' ? noop : refuse('not-found', 'Call not found.');
  const isCaller = uid != null && uid === call.callerId;
  const isCallee = uid != null && uid === call.calleeId;
  const ringing = call.state === STATE.ringing;
  const accepted = call.state === STATE.accepted;

  switch (action) {
    case 'answer':
      if (!isCallee) return refuse('permission-denied', 'Not your call to answer.');
      if (accepted) return refuse('failed-precondition', 'already-answered');
      if (!ringing) return refuse('failed-precondition', `call-${call.state}`);
      if (now > ringEndOf(call) + ANSWER_GRACE_MS) {
        return { state: STATE.missed, endReason: 'timeout', ...refuse('failed-precondition', 'call-missed') };
      }
      return { state: STATE.accepted, endReason: null };

    case 'decline':
    case 'busy':
      if (!isCallee) return refuse('permission-denied', 'Not your call to decline.');
      if (!ringing) return noop;
      return action === 'busy'
        ? { state: STATE.busy, endReason: 'busy' }
        : { state: STATE.declined, endReason: 'declined' };

    case 'cancel':
      if (!isCaller) return refuse('permission-denied', 'Not your call to cancel.');
      if (!ringing) return noop;
      return stopRinging(call, now, 'cancelled');

    case 'end':
      if (!isCaller && !isCallee) return refuse('permission-denied', 'Not your call.');
      if (accepted) return { state: STATE.ended, endReason: 'hangup' };
      if (!ringing) return noop;
      return isCaller
        ? stopRinging(call, now, 'cancelled')
        : { state: STATE.declined, endReason: 'declined' };

    case 'timeout':
      // A task that ran a moment early: the sweep (or the caller) closes it.
      if (!ringing || now < ringEndOf(call) - 1000) return noop;
      return { state: STATE.missed, endReason: 'timeout' };

    case 'left':
      if (accepted && (isCaller || isCallee)) return { state: STATE.ended, endReason: 'left' };
      // The caller's app died while ringing.
      if (ringing && isCaller) return stopRinging(call, now, 'caller-left');
      return noop;

    case 'roomFinished':
      return accepted ? { state: STATE.ended, endReason: 'room-finished' } : noop;

    case 'lost':
      if (accepted) return { state: STATE.ended, endReason: 'lost' };
      if (ringing && now > ringEndOf(call) + STALE_RING_MS) {
        return { state: STATE.missed, endReason: 'timeout' };
      }
      return noop;

    case 'close':
      if (accepted) return { state: STATE.ended, endReason: reason || 'closed' };
      if (ringing) return { state: STATE.cancelled, endReason: reason || 'closed' };
      return noop;

    default:
      return refuse('invalid-argument', `Unknown action ${action}.`);
  }
}

/** The outcome a finished call shows in the chat. */
function outcomeOf(state) {
  return state === STATE.ended ? 'completed' : state;
}

/** Talk time: from the answer to [endedAt]; 0 when never answered. */
function durationOf(call, endedAt) {
  const from = millisOf(call.acceptedAt);
  return from == null ? 0 : Math.max(0, endedAt - from);
}

/** A call the callee should hear about as missed. */
function isMissedOutcome(outcome) {
  return MISSED_OUTCOMES.has(outcome);
}

/**
 * The chat message a finished call leaves (chats/{chatId}/messages/{callId}),
 * written by the server only. [timestamps]: { server, at(ms) } so this stays
 * free of Firestore. It follows the chat's disappearing setting
 * ([retentionDays]); otherwise the server holds it 30 days, like any message.
 */
function callEntry(callId, call, { state, durationMs, retentionDays, now, server, at }) {
  const days = retentionDays > 0 ? retentionDays : 30;
  const expireAt = at(now + days * 86400e3);
  return {
    id: callId,
    senderId: call.callerId,
    type: 'call',
    text: '',
    call: {
      callId,
      callType: call.type,
      outcome: outcomeOf(state),
      durationMs,
      startedAt: call.createdAt,
    },
    createdAt: server,
    updatedAt: server,
    sentAt: at(now),
    expireAt,
    ...(retentionDays > 0 ? { disappearAt: expireAt } : {}),
  };
}

/** "3:12" or "1:02:05". */
function clock(ms) {
  const total = Math.max(0, Math.round(ms / 1000));
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = String(total % 60).padStart(2, '0');
  return h ? `${h}:${String(m).padStart(2, '0')}:${s}` : `${m}:${s}`;
}

/** The chat list and push line for a call entry (the server's neutral one). */
function callPreview(call) {
  const c = call || {};
  const kind = c.callType === 'video' ? 'video' : 'voice';
  const Kind = kind[0].toUpperCase() + kind.slice(1);
  if (isMissedOutcome(c.outcome)) return `Missed ${kind} call`;
  if (c.outcome === 'declined') return `Declined ${kind} call`;
  if (c.outcome === 'completed') return `${Kind} call (${clock(c.durationMs || 0)})`;
  return `${Kind} call`;
}

module.exports = {
  millisOf,
  isActive,
  isFinal,
  isLive,
  ringEndOf,
  decide,
  outcomeOf,
  durationOf,
  isMissedOutcome,
  callEntry,
  callPreview,
  clock,
};

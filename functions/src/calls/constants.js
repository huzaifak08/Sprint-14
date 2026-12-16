/**
 * Call timings and names, shared by the call functions. The app keeps the
 * same values in lib/helpers/call_constants.dart (a test checks they match).
 */

/** How long a call rings before it's missed. */
const RING_TIMEOUT_MS = 30 * 1000;

/** An answer this late after the ring ended still counts (push latency). */
const ANSWER_GRACE_MS = 3 * 1000;

/**
 * A call still "ringing" this long after its ring ended was never closed
 * (the timeout task failed): the sweep marks it missed, and it no longer
 * makes either person busy.
 */
const STALE_RING_MS = 15 * 1000;

/** An accepted call whose room is gone is ended by the sweep after this. */
const LOST_CHECK_AFTER_MS = 2 * 60 * 1000;

/** A LiveKit token is only used to join; reconnects get a fresh one. */
const TOKEN_TTL_SECONDS = 10 * 60;

/** The room closes this long after it empties, or after someone drops. */
const ROOM_EMPTY_TIMEOUT_SECONDS = 30;
const ROOM_DEPARTURE_TIMEOUT_SECONDS = 20;

/** Call docs are deleted (Firestore TTL on expireAt) after this. */
const CALL_DOC_DAYS = 30;

/** Kinds of call; only audio for now (video and screen share later). */
const CALL_TYPES = ['audio'];

/** What a person may publish in each kind of call. */
const PUBLISH_SOURCES = { audio: ['microphone'] };

const STATE = Object.freeze({
  ringing: 'ringing',
  accepted: 'accepted',
  declined: 'declined',
  cancelled: 'cancelled',
  missed: 'missed',
  busy: 'busy',
  ended: 'ended',
  failed: 'failed',
});

/** Pushes for calls (data only; the app draws them). */
const PUSH = Object.freeze({
  ring: 'call.ring',
  stop: 'call.stop',
  missed: 'call.missed',
});

module.exports = {
  RING_TIMEOUT_MS,
  ANSWER_GRACE_MS,
  STALE_RING_MS,
  LOST_CHECK_AFTER_MS,
  TOKEN_TTL_SECONDS,
  ROOM_EMPTY_TIMEOUT_SECONDS,
  ROOM_DEPARTURE_TIMEOUT_SECONDS,
  CALL_DOC_DAYS,
  CALL_TYPES,
  PUBLISH_SOURCES,
  STATE,
  PUSH,
};

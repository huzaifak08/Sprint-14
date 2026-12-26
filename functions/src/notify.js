const { FieldValue } = require('firebase-admin/firestore');
const { getMessaging } = require('firebase-admin/messaging');
const { logger } = require('firebase-functions/v2');

/** Token errors that mean the device is gone for good. */
const DEAD_TOKEN_CODES = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
  'messaging/invalid-argument',
]);

/**
 * Writes a notification to users/{userId}/notifications/{id} and pushes
 * it to the user's devices.
 *
 * Runs at most once per id: if the doc already exists (a retried trigger)
 * nothing is written or pushed. With `replace` (used for invites, whose id
 * is stable per business+user) an existing doc is overwritten unless it
 * already belongs to this `eventId`. With `appDrawn` Android gets data
 * only and the app draws the notification itself (it can add buttons);
 * [data] then also travels in the push.
 *
 * @returns {Promise<boolean>} true when written (and pushed).
 */
async function sendNotification(db, {
  id, userId, kind, title, body, businessId = null, data = {}, eventId, replace = false,
  appDrawn = false,
}) {
  const ref = db.collection('users').doc(userId).collection('notifications').doc(id);
  const doc = {
    id,
    userId,
    businessId,
    type: kind,
    title,
    body,
    data,
    eventId,
    isRead: false,
    readAt: null,
    createdAt: FieldValue.serverTimestamp(),
  };

  const written = await db.runTransaction(async (tx) => {
    // A deleted account gets nothing (and isn't re-created by this write).
    const user = await tx.get(db.collection('users').doc(userId));
    if (!user.exists) return false;
    const snap = await tx.get(ref);
    if (snap.exists && (!replace || snap.get('eventId') === eventId)) return false;
    tx.set(ref, doc);
    return true;
  });
  if (!written) return false;

  if (appDrawn) {
    await sendToDevices(db, userId, appDrawnPushMessage({ id, kind, title, body, data }));
  } else {
    await push(db, userId, { id, kind, title, body, businessId });
  }
  return true;
}

/**
 * Sends a push to every device of [userId]; prunes tokens that are dead.
 * [data] adds string fields to the payload; pushes with the same [tag]
 * replace each other on Android and group together on iOS.
 */
async function push(db, userId, { id, kind, title, body, businessId, data = {}, tag }) {
  await sendToDevices(db, userId, {
    notification: { title, body },
    data: {
      ...strings(data),
      notificationId: id,
      type: kind,
      businessId: businessId || '',
    },
    android: {
      priority: 'high',
      notification: {
        channelId: 'digital_munshi_general',
        sound: 'default',
        ...(tag ? { tag } : {}),
      },
    },
    apns: {
      headers: { 'apns-priority': '10' },
      payload: {
        aps: {
          sound: 'default',
          badge: 1,
          // Wakes the app on iPhone too, so it can act on the push in the
          // background (a chat message marks itself delivered).
          'content-available': 1,
          ...(tag ? { 'thread-id': tag } : {}),
        },
      },
    },
  });
}

/**
 * The FCM message for a chat message. Android gets data only: the app
 * draws the notification itself, grouped per chat with Reply and Mark as
 * read (a system-drawn one can't have them). iPhone shows the alert.
 */
function chatPushMessage({ id, title, body, data = {}, tag }) {
  return {
    data: {
      ...strings(data),
      notificationId: id,
      type: 'chat.message',
      title: title || '',
      body: body || '',
    },
    android: { priority: 'high' },
    apns: {
      headers: { 'apns-priority': '10' },
      payload: {
        aps: {
          alert: { title, body },
          sound: 'default',
          badge: 1,
          'content-available': 1,
          ...(tag ? { 'thread-id': tag } : {}),
        },
      },
    },
  };
}

/**
 * A push the app draws on Android (data only: title, body and [data]),
 * so it can carry buttons; iPhone shows the alert.
 */
function appDrawnPushMessage({ id, kind, title, body, data = {} }) {
  return {
    data: {
      ...strings(data),
      notificationId: id,
      type: kind,
      title: title || '',
      body: body || '',
    },
    android: { priority: 'high' },
    apns: {
      headers: { 'apns-priority': '10' },
      payload: { aps: { alert: { title, body }, sound: 'default', badge: 1 } },
    },
  };
}

/** Pushes a chat message to [userId]'s devices ([chatPushMessage]). */
async function pushChat(db, userId, message) {
  await sendToDevices(db, userId, chatPushMessage(message));
}

/**
 * A push the user doesn't see: wakes the app on [userId]'s devices with
 * [data] (e.g. a muted chat's message, to mark it delivered).
 */
async function pushSilent(db, userId, { kind, data = {} }) {
  await sendToDevices(db, userId, {
    data: { ...strings(data), type: kind },
    android: { priority: 'high' },
    apns: {
      headers: { 'apns-priority': '5', 'apns-push-type': 'background' },
      payload: { aps: { 'content-available': 1 } },
    },
  });
}

/**
 * A call push (ring, stop, missed call): data only and high priority, for
 * Android, where the app rings and draws it itself. [ttlSeconds]: a ring
 * that arrives after the call stopped ringing is useless, so it expires.
 * iPhone has no calls yet: no alert is sent there.
 */
function callPushMessage(data, ttlSeconds) {
  return {
    data: strings(data),
    android: { priority: 'high', ttl: ttlSeconds * 1000 },
  };
}

/** Pushes a call event to every device of [userId] ([callPushMessage]). */
async function pushCall(db, userId, data, { ttlSeconds = 60 } = {}) {
  await sendToDevices(db, userId, callPushMessage(data, ttlSeconds));
}

/** FCM data values must be strings. */
function strings(data) {
  return Object.fromEntries(Object.entries(data).map(([k, v]) => [k, String(v ?? '')]));
}

/** Sends [message] to every device of [userId]; prunes tokens that are dead. */
async function sendToDevices(db, userId, message) {
  const userRef = db.collection('users').doc(userId);
  const tokens = ((await userRef.get()).get('deviceTokens') || []).filter(Boolean);
  if (tokens.length === 0) return;

  const res = await getMessaging().sendEachForMulticast({ tokens, ...message });

  const dead = res.responses
    .map((r, i) => (!r.success && DEAD_TOKEN_CODES.has(r.error?.code) ? tokens[i] : null))
    .filter(Boolean);
  if (dead.length) {
    await userRef.update({ deviceTokens: FieldValue.arrayRemove(...dead) });
    logger.info('Pruned dead device tokens', { userId, count: dead.length });
  }
}

/** Updates the state shown on a member's invite notification, if it exists. */
async function setInviteStatus(db, userId, notificationId, status) {
  const ref = db.collection('users').doc(userId).collection('notifications').doc(notificationId);
  try {
    await ref.update({ 'data.status': status });
  } catch (e) {
    if (e.code !== 5) throw e; // 5 = NOT_FOUND: the user deleted it
  }
}

module.exports = {
  sendNotification, setInviteStatus, push, pushChat, pushSilent, chatPushMessage,
  pushCall, callPushMessage, appDrawnPushMessage,
};

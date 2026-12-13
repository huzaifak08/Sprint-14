const { FieldValue, Timestamp } = require('firebase-admin/firestore');
const { logger } = require('firebase-functions/v2');
const { activityEntries } = require('./activity');
const { appUserId } = require('./actor');

/** How long entries are kept (Firestore TTL policy on `expireAt`). */
const KEEP_DAYS = 365;

/**
 * Writes activity-log entries for one document change to
 * businesses/{businessId}/activity. Only changes made by a signed-in app
 * user are logged, with that user as the actor (taken from the trigger's
 * auth context, so it can't be faked); writes by the server itself, such
 * as stock moved by a sale, are skipped. Retries reuse the same ids, so
 * nothing is logged twice. Never throws: the log must not hold up the
 * work it describes.
 *
 * @param {FirebaseFirestore.Firestore} db
 * @param {{id: string, authType?: string, authId?: string}} event
 * @param {'sale'|'expense'|'product'|'participant'|'business'} kind
 */
async function logActivity(db, event, kind, { businessId, docId, before, after, memberId }) {
  try {
    const actorId = appUserId(event);
    if (!actorId) return;
    const businessRef = db.collection('businesses').doc(businessId);
    const business = await businessRef.get();
    // Being deleted (or gone): don't leave entries behind.
    if (!business.exists || business.get('deletedAt')) return;

    const memberName = memberId ? await nameOf(db, memberId) : '';
    const entries = activityEntries(kind, before, after, docId, {
      currency: business.get('currency') || '',
      memberName,
      actorId,
    });
    if (!entries.length) return;

    const actorName = await nameOf(db, actorId);
    const expireAt = Timestamp.fromMillis(Date.now() + KEEP_DAYS * 86400e3);
    const batch = db.batch();
    entries.forEach((e, i) => {
      const id = `${event.id}_${i}`;
      batch.set(businessRef.collection('activity').doc(id), {
        id,
        ...e,
        actorId,
        actorName,
        createdAt: FieldValue.serverTimestamp(),
        expireAt,
      });
    });
    await batch.commit();
  } catch (e) {
    logger.error('Activity log failed', { businessId, kind, docId, error: String(e) });
  }
}

async function nameOf(db, uid) {
  const user = await db.collection('users').doc(uid).get();
  return user.get('name') || user.get('email') || '';
}

module.exports = { logActivity };

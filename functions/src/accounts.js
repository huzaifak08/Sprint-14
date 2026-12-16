const { FieldValue } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');
const { deleteChatsOf } = require('./chat');

/**
 * Document id in userEmails/ for [email]: trimmed and lowercased. Null when
 * the address can't be a Firestore document id (it would contain a '/').
 * The app builds the same key (ParticipantService.emailKey).
 */
function emailKey(email) {
  if (typeof email !== 'string') return null;
  const key = email.trim().toLowerCase();
  if (!key || key.includes('/') || key === '.' || key === '..') return null;
  return key;
}

/** Deletes every document [query] matches, in batches. */
async function deleteAll(db, query) {
  for (;;) {
    const snap = await query.limit(400).get();
    if (snap.empty) return;
    const batch = db.batch();
    for (const doc of snap.docs) batch.delete(doc.ref);
    await batch.commit();
    if (snap.size < 400) return;
  }
}

/**
 * Points userEmails/{email} at [uid] for the account's Firebase Auth email
 * (never the profile's email field, which the user can edit), and removes
 * any older entries of the same user. With no Auth account, all of the
 * user's entries are removed.
 */
async function syncUserEmail(db, uid) {
  let key = null;
  try {
    key = emailKey((await getAuth().getUser(uid)).email);
  } catch (e) {
    if (e.code !== 'auth/user-not-found') throw e;
  }

  const stale = await db.collection('userEmails').where('uid', '==', uid).get();
  const batch = db.batch();
  for (const doc of stale.docs) {
    if (doc.id !== key) batch.delete(doc.ref);
  }
  if (key) batch.set(db.collection('userEmails').doc(key), { uid });
  await batch.commit();
  return key;
}

/**
 * Removes everything that belongs to a deleted account:
 *  - businesses it owns, with all their data, staff links and files
 *  - its memberships in other people's businesses
 *  - event ledgers it created, with their people, entries and milestones
 *  - its own profile, ledgers, projects, notifications and files
 *  - its email lookup entry
 *  - its direct-message chats (both sides)
 * Records it made inside other people's businesses (sales, expenses,
 * activity) stay: they are that business's books. In other people's events
 * it is only unlinked (the person's name and balances stay).
 *
 * Safe to run again: each step deletes whatever is left.
 */
async function deleteUserData(db, bucket, uid, { endCalls } = {}) {
  // A call in progress ends first, so the other person isn't left in it.
  if (endCalls) await endCalls(uid);
  const owned = await db.collection('businesses').where('ownerId', '==', uid).get();
  for (const business of owned.docs) {
    // Stops activity logging for the deletions below (see logActivity).
    await business.ref.update({ deletedAt: FieldValue.serverTimestamp() });
    await deleteAll(db, db.collection('participants').where('businessId', '==', business.id));
    await db.recursiveDelete(business.ref);
    if (bucket) await bucket.deleteFiles({ prefix: `businesses/${business.id}/` });
  }

  await deleteAll(db, db.collection('participants').where('userId', '==', uid));

  const events = await db.collection('event_ledgers').where('creatorId', '==', uid).get();
  for (const event of events.docs) {
    for (const name of [
      'event_participants',
      'event_transactions',
      'event_settlement_milestones',
      'event_savings_entries',
    ]) {
      await deleteAll(db, db.collection(name).where('eventId', '==', event.id));
    }
    await event.ref.delete();
  }

  const links = await db.collection('event_participants').where('userId', '==', uid).get();
  for (const link of links.docs) {
    await link.ref.update({ userId: FieldValue.delete() });
  }

  await deleteChatsOf(db, uid);
  await db.collection('presence').doc(uid).delete();
  await db.recursiveDelete(db.collection('users').doc(uid));
  await deleteAll(db, db.collection('userEmails').where('uid', '==', uid));
  if (bucket) await bucket.deleteFiles({ prefix: `users/${uid}/` });

  return { businesses: owned.size, events: events.size };
}

module.exports = { emailKey, syncUserEmail, deleteUserData };

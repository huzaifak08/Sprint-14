const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { setGlobalOptions, logger } = require('firebase-functions/v2');
const { onDocumentWrittenWithAuthContext } = require('firebase-functions/v2/firestore');
const { reconcileSale } = require('./src/reconcileSale');
const { teamEvents, notificationText } = require('./src/teamEvents');
const { sendNotification, setInviteStatus, push } = require('./src/notify');
const {
  onMessageWritten, cleanUpChatsAfterLeaving, clearChat, deleteOldChatFiles,
} = require('./src/chat');
const { appUserId } = require('./src/actor');
const { logActivity } = require('./src/logActivity');
const { syncUserEmail, deleteUserData } = require('./src/accounts');
const { getStorage } = require('firebase-admin/storage');
const functionsV1 = require('firebase-functions/v1');
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { onSchedule } = require('firebase-functions/v2/scheduler');

/** before / after data of a write event (null when absent). */
const sides = (event) => ({
  before: event.data.before.exists ? event.data.before.data() : null,
  after: event.data.after.exists ? event.data.after.data() : null,
});

initializeApp();

// Must match the Firestore database location (Firebase console ->
// Firestore -> Data, shown at the top). Change before the first deploy.
const REGION = process.env.FUNCTIONS_REGION || 'us-central1';
setGlobalOptions({ region: REGION, maxInstances: 10 });

/**
 * Every create, edit or delete of a sale: move product stock by the
 * difference and recompute the sale's private cost and profit.
 * Phones never write stock or costs for sales.
 */
exports.onSaleWritten = onDocumentWrittenWithAuthContext(
  { document: 'businesses/{businessId}/sales/{saleId}', retry: true },
  async (event) => {
    const { businessId, saleId } = event.params;
    const db = getFirestore();
    const result = await reconcileSale(db, businessId, saleId);
    logger.info('Sale reconciled', { businessId, saleId, ...result });
    await logActivity(db, event, 'sale', { businessId, docId: saleId, ...sides(event) });
  },
);

/** Activity log for expenses. */
exports.onExpenseWritten = onDocumentWrittenWithAuthContext(
  { document: 'businesses/{businessId}/expenses/{expenseId}', retry: true },
  async (event) => {
    const { businessId, expenseId } = event.params;
    await logActivity(getFirestore(), event, 'expense', {
      businessId, docId: expenseId, ...sides(event),
    });
  },
);

/** Activity log for products (edits and manual stock adjustments). */
exports.onProductWritten = onDocumentWrittenWithAuthContext(
  { document: 'businesses/{businessId}/products/{productId}', retry: true },
  async (event) => {
    const { businessId, productId } = event.params;
    const db = getFirestore();
    const { before, after } = sides(event);
    await logActivity(db, event, 'product', {
      businessId, docId: productId, before, after,
    });
    // A product deleted by someone who can't see costs leaves its cost
    // record behind; clear it here.
    if (before && !after) {
      await db.doc(`businesses/${businessId}/productCosts/${productId}`)
        .delete();
    }
  },
);

/** Activity log for business details and settings. */
exports.onBusinessWritten = onDocumentWrittenWithAuthContext(
  { document: 'businesses/{businessId}', retry: true },
  async (event) => {
    const { businessId } = event.params;
    await logActivity(getFirestore(), event, 'business', {
      businessId, docId: businessId, ...sides(event),
    });
  },
);

/**
 * Every direct message written: keeps the chat's preview and the other
 * person's unread count, and pushes new messages to them.
 */
exports.onChatMessageWritten = onDocumentWritten(
  { document: 'chats/{chatId}/messages/{messageId}', retry: true },
  async (event) => {
    const { chatId, messageId } = event.params;
    const db = getFirestore();
    const { before, after } = sides(event);
    await onMessageWritten(db, {
      chatId,
      messageId,
      before,
      after,
      push: (userId, message) => push(db, userId, message),
      deleteFile: (path) => getStorage().bucket().file(path).delete({ ignoreNotFound: true })
        .catch((e) => logger.warn('Chat photo not deleted', { path, error: String(e) })),
    });
  },
);

/**
 * "Clear chat": deletes every message for both people, leaving a note.
 * Only on the server, so people can't delete each other's messages.
 */
exports.clearChat = onCall(async (request) => {
  const auth = request.auth;
  if (!auth || auth.token.email_verified !== true) {
    throw new HttpsError('unauthenticated', 'Sign in with a verified email first.');
  }
  const chatId = request.data && request.data.chatId;
  if (typeof chatId !== 'string' || !chatId || chatId.includes('/')) {
    throw new HttpsError('invalid-argument', 'chatId is required.');
  }
  const ok = await clearChat(getFirestore(), chatId, auth.uid);
  if (!ok) throw new HttpsError('permission-denied', 'This is not your chat.');
  return { ok: true };
});

/**
 * Daily: removes chat photos whose message was never written (or somehow
 * outlived it). Messages delete their own photos; this is the safety net.
 */
exports.cleanUpChatPhotos = onSchedule(
  { schedule: 'every day 03:30', timeZone: 'UTC' },
  async () => {
    const deleted = await deleteOldChatFiles();
    if (deleted) logger.info('Old chat photos deleted', { deleted });
  },
);

/** User ids of a business's joined, unsuspended managers. */
async function activeManagers(db, businessId) {
  const snap = await db.collection('participants')
    .where('businessId', '==', businessId)
    .where('role', 'in', ['manager', 'admin'])
    .get();
  return snap.docs
    .map((d) => d.data())
    .filter((p) => (p.status ?? 'active') === 'active' && p.isActive !== false)
    .map((p) => p.userId);
}

/** Id of a member's invite notification: one per business + user. */
const inviteNotificationId = (linkId) => `invite_${linkId}`;

/**
 * Every change to a team link (participants/{businessId_userId}): invites,
 * answers, role changes, suspensions and removals. Keeps the business's
 * participantIds roster in step and writes the notifications (with pushes)
 * for the member and the inviter. Phones never write notifications.
 */
exports.onParticipantWritten = onDocumentWrittenWithAuthContext(
  { document: 'participants/{linkId}', retry: true },
  async (event) => {
    const { linkId } = event.params;
    const { before, after } = sides(event);
    const link = after || before;
    const { businessId, userId } = link;
    if (!businessId || !userId) return;

    const db = getFirestore();
    await logActivity(db, event, 'participant', {
      businessId, docId: linkId, before, after, memberId: userId,
    });

    const actorId = appUserId(event);
    const plan = teamEvents(before, after, Date.now(), actorId);
    if (!plan.notify.length && !plan.inviteStatus && !plan.roster) return;

    const businessRef = db.collection('businesses').doc(businessId);

    if (plan.roster) {
      const change = plan.roster === 'add'
        ? FieldValue.arrayUnion(userId)
        : FieldValue.arrayRemove(userId);
      try {
        await businessRef.update({ participantIds: change });
      } catch (e) {
        if (e.code !== 5) throw e; // business already deleted
      }
      // Gone from the business: drop chats with people they no longer share
      // a business with.
      if (plan.roster === 'remove') {
        const removed = await cleanUpChatsAfterLeaving(db, businessId, userId);
        if (removed) logger.info('Chats removed after leaving', { businessId, userId, removed });
      }
    }

    if (plan.inviteStatus && plan.inviteStatus !== 'pending') {
      await setInviteStatus(db, userId, inviteNotificationId(linkId), plan.inviteStatus);
    }
    if (!plan.notify.length) return;

    const inviterId = link.invitedBy || null;
    const [business, member, inviter] = await Promise.all([
      businessRef.get(),
      db.collection('users').doc(userId).get(),
      inviterId ? db.collection('users').doc(inviterId).get() : null,
    ]);
    const context = {
      businessName: business.get('name') || '',
      memberName: member.get('name') || member.get('email') || '',
      inviterName: inviter?.get('name') || '',
      role: link.role,
    };

    // The member is told only about changes meant for them.
    const recipientsFor = async (to) => {
      if (to === 'member') return [userId];
      const ids = to === 'owner' ? [business.get('ownerId')]
        : to === 'managers' ? [business.get('ownerId'), ...await activeManagers(db, businessId)]
        : [inviterId];
      return [...new Set(ids)].filter((id) => id && id !== userId);
    };

    for (const { kind, to, permission, expiresAt } of plan.notify) {
      for (const recipient of await recipientsFor(to)) {
        const isInvite = kind === 'team.invite';
        const { title, body } = notificationText(kind, { ...context, permission, expiresAt });
        const suffix = permission ? `_${permission}` : '';
        await sendNotification(db, {
          id: isInvite ? inviteNotificationId(linkId) : `${event.id}_${kind}${suffix}`,
          replace: isInvite,
          eventId: event.id,
          userId: recipient,
          kind,
          title,
          body,
          businessId,
          data: {
            linkId,
            role: link.role,
            businessName: context.businessName,
            memberId: userId,
            ...(permission ? { permission, expiresAt: expiresAt ?? null } : {}),
            ...(isInvite ? { status: 'pending', inviterName: context.inviterName } : {}),
          },
        });
      }
    }
    logger.info('Team change handled', { linkId, actorId, authType: event.authType, ...plan });
  },
);

/**
 * Keeps the invite lookup userEmails/{email} -> { uid } in step with the
 * account's Firebase Auth email. Runs when a profile is created or deleted
 * (or its email field changes); device-token updates are skipped.
 */
exports.onUserWritten = onDocumentWritten(
  { document: 'users/{userId}', retry: true },
  async (event) => {
    const { before, after } = sides(event);
    if (before && after && before.email === after.email) return;
    const key = await syncUserEmail(getFirestore(), event.params.userId);
    logger.info('Email lookup updated', { userId: event.params.userId, indexed: !!key });
  },
);

/**
 * Account deleted (from the app's Delete account, or the console): remove
 * the account's data. See deleteUserData for what is kept.
 */
exports.onAccountDeleted = functionsV1
  .region(REGION)
  .auth.user()
  .onDelete(async (user) => {
    const result = await deleteUserData(getFirestore(), getStorage().bucket(), user.uid);
    logger.info('Account data deleted', { userId: user.uid, ...result });
  });

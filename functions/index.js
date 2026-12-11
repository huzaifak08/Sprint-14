const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { setGlobalOptions, logger } = require('firebase-functions/v2');
const { onDocumentWrittenWithAuthContext } = require('firebase-functions/v2/firestore');
const { reconcileSale } = require('./src/reconcileSale');
const { teamEvents, notificationText } = require('./src/teamEvents');
const { sendNotification, setInviteStatus } = require('./src/notify');
const { logActivity } = require('./src/logActivity');
const { syncUserEmail, deleteUserData } = require('./src/accounts');
const { getStorage } = require('firebase-admin/storage');
const functionsV1 = require('firebase-functions/v1');
const { onDocumentWritten } = require('firebase-functions/v2/firestore');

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
    await logActivity(getFirestore(), event, 'product', {
      businessId, docId: productId, ...sides(event),
    });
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

    const actorId = event.authType === 'app_user' ? event.authId : null;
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

    for (const { kind, to, permission, expiresAt } of plan.notify) {
      const recipient = to === 'member' ? userId
        : to === 'owner' ? business.get('ownerId')
        : inviterId;
      if (!recipient) continue;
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
    logger.info('Team change handled', { linkId, ...plan });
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

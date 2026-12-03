const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { setGlobalOptions, logger } = require('firebase-functions/v2');
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const { reconcileSale } = require('./src/reconcileSale');
const { teamEvents, notificationText } = require('./src/teamEvents');
const { sendNotification, setInviteStatus } = require('./src/notify');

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
exports.onSaleWritten = onDocumentWritten(
  { document: 'businesses/{businessId}/sales/{saleId}', retry: true },
  async (event) => {
    const { businessId, saleId } = event.params;
    const result = await reconcileSale(getFirestore(), businessId, saleId);
    logger.info('Sale reconciled', { businessId, saleId, ...result });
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
exports.onParticipantWritten = onDocumentWritten(
  { document: 'participants/{linkId}', retry: true },
  async (event) => {
    const { linkId } = event.params;
    const before = event.data.before.exists ? event.data.before.data() : null;
    const after = event.data.after.exists ? event.data.after.data() : null;
    const link = after || before;
    const { businessId, userId } = link;
    if (!businessId || !userId) return;

    const plan = teamEvents(before, after);
    if (!plan.notify.length && !plan.inviteStatus && !plan.roster) return;

    const db = getFirestore();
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
      const recipient = to === 'member' ? userId : inviterId;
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

const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { setGlobalOptions, logger } = require('firebase-functions/v2');
const { onDocumentWrittenWithAuthContext } = require('firebase-functions/v2/firestore');
const { reconcileSale } = require('./src/reconcileSale');
const { teamEvents, notificationText } = require('./src/teamEvents');
const {
  sendNotification, setInviteStatus, pushChat, pushSilent, pushCall,
} = require('./src/notify');
const {
  onMessageWritten, cleanUpChatsAfterLeaving, deleteOldChatFiles,
} = require('./src/chat');
const { appUserId } = require('./src/actor');
const { logActivity } = require('./src/logActivity');
const { syncUserEmail, deleteUserData } = require('./src/accounts');
const { getStorage } = require('firebase-admin/storage');
const functionsV1 = require('firebase-functions/v1');
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { onRequest } = require('firebase-functions/v2/https');
const { onTaskDispatched } = require('firebase-functions/v2/tasks');
const { defineSecret } = require('firebase-functions/params');
const { getFunctions } = require('firebase-admin/functions');
const calls = require('./src/calls/calls');
const { liveKit } = require('./src/calls/livekit');
const { RING_TIMEOUT_MS } = require('./src/calls/constants');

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
      push: (userId, message) => pushChat(db, userId, message),
      pushSilent: (userId, message) => pushSilent(db, userId, message),
      deleteFile: (path) => getStorage().bucket().file(path).delete({ ignoreNotFound: true })
        .catch((e) => logger.warn('Chat photo not deleted', { path, error: String(e) })),
    });
  },
);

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
        const removed = await cleanUpChatsAfterLeaving(db, businessId, userId, {
          endCalls: (chatId, uid) => calls.endActiveCallOf(db, callDeps({ livekit: false }), uid, {
            chatId, reason: 'chat-closed',
          }),
        });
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
    const db = getFirestore();
    const result = await deleteUserData(db, getStorage().bucket(), user.uid, {
      endCalls: (uid) => calls.endActiveCallOf(db, callDeps({ livekit: false }), uid, {
        reason: 'account-deleted',
      }),
    });
    logger.info('Account data deleted', { userId: user.uid, ...result });
  });

// ---------------------------------------------------------------- calls
// 1:1 calls over LiveKit (see src/calls). The LiveKit address and keys are
// secrets (firebase functions:secrets:set LIVEKIT_URL / LIVEKIT_API_KEY /
// LIVEKIT_API_SECRET); never in the app or the repo.
const LIVEKIT_URL = defineSecret('LIVEKIT_URL');
const LIVEKIT_API_KEY = defineSecret('LIVEKIT_API_KEY');
const LIVEKIT_API_SECRET = defineSecret('LIVEKIT_API_SECRET');
const callSecrets = [LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET];

/**
 * What the call handlers use. [livekit]: false where the secrets aren't
 * mounted (leaving a business, account deletion): phones leave the room
 * themselves when they see the call end.
 */
function callDeps({ livekit = true } = {}) {
  const db = getFirestore();
  return {
    now: Date.now,
    livekit: livekit ? liveKit({
      url: LIVEKIT_URL.value().trim(),
      apiKey: LIVEKIT_API_KEY.value().trim(),
      apiSecret: LIVEKIT_API_SECRET.value().trim(),
    }) : null,
    push: (uid, data, opts) => pushCall(db, uid, data, opts),
    enqueueTimeout: (callId) => getFunctions()
      .taskQueue(`locations/${REGION}/functions/callTimeout`)
      .enqueue({ callId }, { scheduleDelaySeconds: Math.ceil(RING_TIMEOUT_MS / 1000) + 1 }),
  };
}

/** A callable for a signed-in, verified user: handler(db, deps, uid, data). */
function callCallable(handler) {
  return onCall({ secrets: callSecrets }, async (request) => {
    const auth = request.auth;
    if (!auth) throw new HttpsError('unauthenticated', 'Sign in first.');
    if (auth.token.email_verified !== true) throw new HttpsError('permission-denied', 'Verify your email first.');
    return handler(getFirestore(), callDeps(), auth.uid, request.data || {});
  });
}

/** Calls the other person in a chat; returns the caller's join token. */
exports.startCall = callCallable(calls.startCall);
/** The callee answers; returns their join token. */
exports.answerCall = callCallable(calls.answerCall);
exports.declineCall = callCallable(calls.declineCall);
/** The callee's phone got the ring: the caller sees "Ringing…". */
exports.ringingCall = callCallable(calls.ringingCall);
exports.cancelCall = callCallable(calls.cancelCall);
exports.endCall = callCallable(calls.endCall);

/** Queued by startCall: a call still ringing when the ring is over is missed. */
exports.callTimeout = onTaskDispatched(
  {
    secrets: callSecrets,
    retryConfig: { maxAttempts: 5, minBackoffSeconds: 5 },
    rateLimits: { maxConcurrentDispatches: 50 },
  },
  async (request) => {
    await calls.timeoutCall(getFirestore(), callDeps(), request.data && request.data.callId);
  },
);

/**
 * LiveKit's webhook (set in the LiveKit project's settings). Only events
 * signed with our API secret are used: someone leaving the room, or the
 * room closing, ends the call.
 */
exports.livekitWebhook = onRequest({ secrets: callSecrets }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).send('POST only');
    return;
  }
  const deps = callDeps();
  let event;
  try {
    event = await deps.livekit.receive(req.rawBody.toString('utf8'), req.get('Authorization'));
  } catch (e) {
    logger.warn('LiveKit webhook refused', { error: String(e) });
    res.status(401).send('Bad signature');
    return;
  }
  await calls.handleWebhook(getFirestore(), deps, event);
  res.status(200).send('ok');
});

/** Safety net for calls whose timeout task or webhook never came. */
exports.sweepCalls = onSchedule(
  { schedule: 'every 5 minutes', secrets: callSecrets },
  async () => {
    const closed = await calls.sweepCalls(getFirestore(), callDeps());
    if (closed) logger.info('Stuck calls closed', { closed });
  },
);

// ------------------------------------------------------------- projects
// The owner's client projects (users/{uid}/projects): daily reminders, and
// the endpoint the scheduled Claude task reports Google Play and IARC
// emails to (see PROJECTS_SETUP.md). Logic in src/projects.js.
const projects = require('./src/projects');
const crypto = require('node:crypto');

const PROJECTS_API_KEY = defineSecret('PROJECTS_API_KEY');

/** Every client project, with its id and its owner's uid. */
async function allProjects(db) {
  const snap = await db.collectionGroup('projects').get();
  return snap.docs
    .filter((d) => d.ref.parent.parent?.parent?.id === 'users')
    .map((d) => ({ ...d.data(), id: d.id, ownerId: d.ref.parent.parent.id, ref: d.ref }));
}

/** Daily at 10:00 Pakistan time: testing day 13/14, releases due, late IARC. */
exports.projectReminders = onSchedule(
  { schedule: '0 10 * * *', timeZone: projects.TIME_ZONE },
  async () => {
    const db = getFirestore();
    const now = new Date();
    let sent = 0;
    for (const project of await allProjects(db)) {
      for (const r of projects.remindersFor(project, now)) {
        const written = await sendNotification(db, {
          id: r.key,
          eventId: r.key,
          userId: project.ownerId,
          kind: r.kind,
          title: r.title,
          body: r.body,
          data: { projectId: project.id, appName: project.appName || '' },
          appDrawn: true,
        });
        if (written) sent += 1;
      }
    }
    if (sent) logger.info('Project reminders sent', { sent });
  },
);

/** Whether [header] is "Bearer <key>" (compared in constant time). */
function hasProjectsKey(header) {
  const key = PROJECTS_API_KEY.value().trim();
  const given = String(header || '').replace(/^Bearer\s+/i, '').trim();
  if (!key || !given) return false;
  const hash = (s) => crypto.createHash('sha256').update(s).digest();
  return crypto.timingSafeEqual(hash(key), hash(given));
}

/**
 * Called by the scheduled Claude task (Authorization: Bearer <key>), POST
 * JSON:
 *  - { action: 'waiting' } -> { projects: [...] }: what to look for in the
 *    inbox. Only names, package names and client addresses, never
 *    passwords or backup codes.
 *  - { action: 'report', type: 'productionAccess', packageName, emailDate,
 *    messageId } or { action: 'report', type: 'iarc', appName, to,
 *    storefront, emailDate, messageId } -> { status, ... }: moves the
 *    project on and notifies the owner. Reporting the same email again
 *    changes nothing ('already').
 */
exports.projectEmails = onRequest({ secrets: [PROJECTS_API_KEY], invoker: 'public' }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'POST only' });
    return;
  }
  if (!hasProjectsKey(req.get('Authorization'))) {
    res.status(401).json({ error: 'Bad key' });
    return;
  }
  const body = req.body || {};
  const db = getFirestore();
  const all = await allProjects(db);

  if (body.action === 'waiting') {
    const waiting = all
      .map(projects.waitingSummary)
      .filter((p) => p.waitingFor.length);
    res.json({ projects: waiting });
    return;
  }

  if (body.action !== 'report') {
    res.status(400).json({ error: 'Unknown action' });
    return;
  }

  const match = projects.matchProject(all, body);
  if (match.error) {
    logger.info('Project email not matched', { type: body.type, error: match.error });
    res.json({ status: match.error });
    return;
  }

  const found = match.project;
  const now = new Date();
  // Read again in a transaction: the phone may have just changed it.
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(found.ref);
    if (!snap.exists) return { status: 'no-match' };
    const outcome = projects.applyReport({ ...snap.data(), id: snap.id }, body, now);
    if (outcome.status === 'updated') tx.update(found.ref, outcome.fields);
    return outcome;
  });

  if (result.status === 'updated') {
    const note = projects.reportNotification(found, result.field);
    const id = `project_${found.id}_${result.field}`;
    await sendNotification(db, {
      id,
      eventId: id,
      userId: found.ownerId,
      kind: note.kind,
      title: note.title,
      body: note.body,
      data: { projectId: found.id, appName: found.appName || '' },
      appDrawn: true,
    });
  }
  logger.info('Project email reported', {
    projectId: found.id, type: body.type, status: result.status, messageId: body.messageId,
  });
  res.json({
    status: result.status,
    projectId: found.id,
    appName: found.appName || '',
    stage: result.stage || projects.currentStage(found),
  });
});

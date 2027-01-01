// Firestore rules tests. Run from functions/: npm run test:rules
// (starts the Firestore emulator for a demo project; needs Java).
const test = require('node:test');
const { after, before, beforeEach } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  serverTimestamp,
  Timestamp,
  FieldPath,
  deleteField,
  runTransaction,
  collection,
  query,
  where,
  getDocs,
  limit,
  orderBy,
} = require('firebase/firestore');

const BID = 'shop';
let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-munshi',
    firestore: {
      rules: fs.readFileSync(path.join(__dirname, '..', '..', 'firestore.rules'), 'utf8'),
    },
  });
});

after(async () => env && env.cleanup());

const hoursAgo = (h) => Timestamp.fromMillis(Date.now() - h * 3600 * 1000);

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const member = (uid, role, extra = {}) =>
      setDoc(doc(db, 'participants', `${BID}_${uid}`), {
        businessId: BID,
        userId: uid,
        role,
        isActive: true,
        ...extra,
      });
    await setDoc(doc(db, 'businesses', BID), {
      ownerId: 'owner',
      name: 'Shop',
      participantIds: [],
      settings: { utcOffsetMinutes: 0 },
    });
    await member('manager', 'manager');
    await member('admin', 'admin'); // old name, must act as manager
    await member('sam', 'salesman');
    await member('sara', 'salesman');
    await member('gone', 'salesman', { isActive: false });
    await member('pend', 'salesman', { status: 'invited', invitedBy: 'manager' });
    await member('nope', 'salesman', { status: 'declined', invitedBy: 'manager' });
    await setDoc(doc(db, 'users/sam'), { name: 'Sam', email: 'sam@example.com' });
    await setDoc(doc(db, 'users/sara'), { name: 'Sara', email: 'sara@example.com' });
    await setDoc(doc(db, 'userEmails/sam@example.com'), { uid: 'sam' });
    await setDoc(doc(db, 'users/sam/notifications/n1'), { userId: 'sam', title: 'Hi', isRead: false });
    await member('temp', 'salesman', {
      grants: {
        'products.manage': { grantedBy: 'owner', grantedAt: hoursAgo(1), expiresAt: Timestamp.fromMillis(Date.now() + 3600e3) },
        'sales.edit': { grantedBy: 'owner', grantedAt: hoursAgo(9), expiresAt: hoursAgo(1) },
      },
    });

    await setDoc(doc(db, `businesses/${BID}/products/p1`), { title: 'Shirt', currentStock: 5 });
    await setDoc(doc(db, `businesses/${BID}/activity/a1`), { type: 'sale.created', actorId: 'sam' });
    await setDoc(doc(db, `businesses/${BID}/productCosts/p1`), { retailPrice: 100 });
    await setDoc(doc(db, `businesses/${BID}/saleFinancials/s-own`), { profit: 40 });
    await setDoc(doc(db, `businesses/${BID}/sales/s-own`), {
      recordedById: 'sam', recordedAt: hoursAgo(0), soldAtPrice: 140,
    });
    await setDoc(doc(db, `businesses/${BID}/sales/s-old`), {
      recordedById: 'sam', recordedAt: hoursAgo(30), soldAtPrice: 100,
    });
    await setDoc(doc(db, `businesses/${BID}/sales/s-other`), {
      recordedById: 'sara', recordedAt: hoursAgo(0), soldAtPrice: 100,
    });
    await setDoc(doc(db, `businesses/${BID}/expenses/e-other`), {
      recordedById: 'sara', recordedAt: hoursAgo(0), amount: 10,
    });
  });
});

// Every app session past the verify screen has a verified email.
const as = (uid) => env.authenticatedContext(uid, { email_verified: true }).firestore();
const asUnverified = (uid) => env.authenticatedContext(uid, { email_verified: false }).firestore();
const sale = (by, extra = {}) => ({
  recordedById: by, recordedAt: serverTimestamp(), soldAtPrice: 50, items: [], ...extra,
});

// ---------------------------------------------------------------- owner
test('owner can delete the business; managers cannot', async () => {
  await assertFails(deleteDoc(doc(as('manager'), 'businesses', BID)));
  await assertSucceeds(deleteDoc(doc(as('owner'), 'businesses', BID)));
});

// ---------------------------------------------------------------- products
test('products: everyone reads, only managers write, never with a cost', async () => {
  await assertSucceeds(getDoc(doc(as('sam'), `businesses/${BID}/products/p1`)));
  await assertFails(updateDoc(doc(as('sam'), `businesses/${BID}/products/p1`), { currentStock: 99 }));
  await assertSucceeds(updateDoc(doc(as('manager'), `businesses/${BID}/products/p1`), { currentStock: 6 }));
  await assertSucceeds(updateDoc(doc(as('admin'), `businesses/${BID}/products/p1`), { title: 'T' }));
  await assertFails(updateDoc(doc(as('manager'), `businesses/${BID}/products/p1`), { retailPrice: 1 }));
});

test('cost and profit documents are hidden from salesmen', async () => {
  for (const p of [`productCosts/p1`, `saleFinancials/s-own`]) {
    await assertFails(getDoc(doc(as('sam'), `businesses/${BID}/${p}`)));
    await assertSucceeds(getDoc(doc(as('manager'), `businesses/${BID}/${p}`)));
  }
  await assertFails(setDoc(doc(as('manager'), `businesses/${BID}/saleFinancials/x`), { profit: 1 }));
});

// ---------------------------------------------------------------- sales
test('sales: created as myself, stamped now, without profit', async () => {
  const ref = (id) => doc(as('sam'), `businesses/${BID}/sales/${id}`);
  await assertSucceeds(setDoc(ref('a'), sale('sam')));
  await assertFails(setDoc(ref('b'), sale('sara')));
  await assertFails(setDoc(ref('c'), sale('sam', { recordedAt: hoursAgo(48) })));
  await assertFails(setDoc(ref('d'), sale('sam', { profit: 10 })));
});

test('salesmen cannot edit sales; managers can but not authorship', async () => {
  await assertFails(updateDoc(doc(as('sam'), `businesses/${BID}/sales/s-own`), { soldAtPrice: 1 }));
  const m = doc(as('manager'), `businesses/${BID}/sales/s-other`);
  await assertSucceeds(updateDoc(m, { soldAtPrice: 120 }));
  await assertFails(updateDoc(m, { recordedById: 'manager' }));
  await assertFails(updateDoc(m, { profit: 5 }));
});

test('salesman deletes only own sales from today', async () => {
  const ref = (id) => doc(as('sam'), `businesses/${BID}/sales/${id}`);
  await assertFails(deleteDoc(ref('s-old')));
  await assertFails(deleteDoc(ref('s-other')));
  await assertSucceeds(deleteDoc(ref('s-own')));
});

test('managers delete any sale', async () => {
  await assertSucceeds(deleteDoc(doc(as('manager'), `businesses/${BID}/sales/s-old`)));
});

// ---------------------------------------------------------------- expenses
test('expenses: salesmen view and add, delete only own same day', async () => {
  const db = as('sam');
  await assertSucceeds(getDoc(doc(db, `businesses/${BID}/expenses/e-other`)));
  await assertSucceeds(setDoc(doc(db, `businesses/${BID}/expenses/mine`), sale('sam', { amount: 5 })));
  await assertFails(deleteDoc(doc(db, `businesses/${BID}/expenses/e-other`)));
  await assertSucceeds(deleteDoc(doc(db, `businesses/${BID}/expenses/mine`)));
  await assertFails(updateDoc(doc(db, `businesses/${BID}/expenses/e-other`), { amount: 1 }));
});

// ---------------------------------------------------------------- team
const inviteDoc = (actor, uid, role, extra = {}) => ({
  businessId: BID, userId: uid, role, isActive: true, status: 'invited',
  invitedBy: actor, invitedAt: serverTimestamp(), grants: {}, ...extra,
});
const invite = (actor, uid, role, extra) =>
  setDoc(doc(as(actor), 'participants', `${BID}_${uid}`), inviteDoc(actor, uid, role, extra));

test('invites: only into roles ranked below me', async () => {
  await assertSucceeds(invite('manager', 'new1', 'salesman'));
  await assertFails(invite('manager', 'new2', 'manager'));
  await assertSucceeds(invite('owner', 'new3', 'manager'));
  await assertFails(invite('sam', 'new4', 'salesman'));
  await assertFails(invite('owner', 'new5', 'owner'));
});

test('inviting a new person: the app reads the missing link first, in a transaction', async () => {
  // The app's invite runs in a transaction that first gets the (not yet
  // existing) link to check for a pending invite or existing member.
  const inviteInTx = (actor, uid) => {
    const db = as(actor);
    const ref = doc(db, 'participants', `${BID}_${uid}`);
    return runTransaction(db, async (tx) => {
      const snap = await tx.get(ref);
      if (snap.exists()) throw new Error('already there');
      tx.set(ref, inviteDoc(actor, uid, 'salesman'));
    });
  };
  await assertSucceeds(inviteInTx('manager', 'fresh1'));
  await assertSucceeds(inviteInTx('owner', 'fresh2'));
  // Without team.invite (or outside the business) the missing link can't
  // even be read, so membership can't be probed.
  await assertFails(getDoc(doc(as('sam'), 'participants', `${BID}_fresh3`)));
  await assertFails(getDoc(doc(as('stranger'), 'participants', `${BID}_fresh3`)));
  await assertFails(getDoc(doc(as('stranger'), 'participants', `${BID}_sam`)));
});

test('invites start pending, from me, never the owner or myself', async () => {
  await assertFails(invite('manager', 'x1', 'salesman', { status: 'active' }));
  await assertFails(invite('manager', 'x2', 'salesman', { invitedBy: 'owner' }));
  await assertFails(invite('manager', 'owner', 'salesman'));
  await assertFails(invite('manager', 'manager', 'salesman'));
  // Existing members can't be re-invited over; declined ones can.
  await assertFails(invite('manager', 'sam', 'salesman'));
  await assertSucceeds(invite('manager', 'nope', 'salesman'));
});

test('only the invited user answers, once', async () => {
  const answer = (uid, target, status) =>
    updateDoc(doc(as(uid), 'participants', `${BID}_${target}`), {
      status, respondedAt: serverTimestamp(),
    });
  await assertFails(answer('manager', 'pend', 'active'));
  await assertFails(updateDoc(doc(as('pend'), 'participants', `${BID}_pend`), {
    status: 'active', respondedAt: serverTimestamp(), role: 'manager',
  }));
  await assertSucceeds(answer('pend', 'pend', 'active'));
  await assertFails(answer('nope', 'nope', 'active'));
});

test('pending and declined invitees have no access', async () => {
  await assertFails(getDoc(doc(as('pend'), `businesses/${BID}/products/p1`)));
  await assertFails(getDoc(doc(as('pend'), 'businesses', BID)));
  await assertFails(getDoc(doc(as('nope'), `businesses/${BID}/sales/s-own`)));
  // ...but can read their own invite.
  await assertSucceeds(getDoc(doc(as('pend'), 'participants', `${BID}_pend`)));
});

test('withdrawing invites needs team.invite; removing members team.manage', async () => {
  await assertFails(deleteDoc(doc(as('sam'), 'participants', `${BID}_pend`)));
  await assertSucceeds(deleteDoc(doc(as('manager'), 'participants', `${BID}_pend`)));
  await assertSucceeds(deleteDoc(doc(as('manager'), 'participants', `${BID}_sam`)));
});

test('notifications: server-written; user only marks read or deletes', async () => {
  const n = (uid, id) => doc(as(uid), `users/sam/notifications/${id}`);
  await assertFails(setDoc(n('manager', 'fake'), { userId: 'sam', title: 'Pay me' }));
  await assertFails(setDoc(n('sam', 'self'), { userId: 'sam', title: 'x' }));
  await assertFails(getDoc(n('manager', 'n1')));
  await assertSucceeds(updateDoc(n('sam', 'n1'), { isRead: true, readAt: serverTimestamp() }));
  await assertFails(updateDoc(n('sam', 'n1'), { title: 'changed' }));
  await assertSucceeds(deleteDoc(n('sam', 'n1')));
});

test('managers manage salesmen only; no promotion to own rank', async () => {
  const m = as('manager');
  await assertSucceeds(updateDoc(doc(m, 'participants', `${BID}_sam`), { isActive: false }));
  await assertFails(updateDoc(doc(m, 'participants', `${BID}_sara`), { role: 'manager' }));
  await assertFails(updateDoc(doc(m, 'participants', `${BID}_admin`), { isActive: false }));
  await assertFails(deleteDoc(doc(m, 'participants', `${BID}_admin`)));
  await assertSucceeds(updateDoc(doc(as('owner'), 'participants', `${BID}_sara`), { role: 'manager' }));
});

test('extra permissions: granted downward, never owner-only, not to yourself', async () => {
  const grant = (key) => ({
    grants: { [key]: { grantedBy: 'manager', grantedAt: serverTimestamp(), expiresAt: null } },
  });
  await assertSucceeds(updateDoc(doc(as('manager'), 'participants', `${BID}_sam`), grant('products.manage')));
  await assertFails(updateDoc(doc(as('owner'), 'participants', `${BID}_sara`), grant('business.delete')));
  await assertFails(updateDoc(doc(as('sam'), 'participants', `${BID}_sam`), grant('products.manage')));
  await assertFails(updateDoc(doc(as('manager'), 'participants', `${BID}_admin`), grant('sales.edit')));
});

test('one permission at a time, as the app writes it (FieldPath)', async () => {
  const ref = (uid, target) => doc(as(uid), 'participants', `${BID}_${target}`);
  const give = (uid, target, key) => updateDoc(
    ref(uid, target), new FieldPath('grants', key),
    { grantedBy: uid, grantedAt: serverTimestamp(), expiresAt: Timestamp.fromMillis(Date.now() + 5 * 3600e3) },
  );
  await assertSucceeds(give('manager', 'sam', 'sales.viewProfit'));
  await assertFails(give('manager', 'sam', 'business.delete'));
  await assertFails(give('sara', 'sam', 'products.manage'));
  // Not before they accept the invite.
  await assertFails(give('manager', 'pend', 'products.manage'));
  // Taking back: only from lower ranks, by someone with team.grant.
  await assertFails(updateDoc(ref('sam', 'temp'), new FieldPath('grants', 'products.manage'), deleteField()));
  await assertSucceeds(updateDoc(ref('manager', 'temp'), new FieldPath('grants', 'products.manage'), deleteField()));
});

test('active extra permissions apply; expired ones do not', async () => {
  const db = as('temp');
  await assertSucceeds(updateDoc(doc(db, `businesses/${BID}/products/p1`), { currentStock: 7 }));
  await assertFails(updateDoc(doc(db, `businesses/${BID}/sales/s-other`), { soldAtPrice: 1 }));
});

test('suspended members lose access', async () => {
  await assertFails(getDoc(doc(as('gone'), `businesses/${BID}/products/p1`)));
  await assertFails(setDoc(doc(as('gone'), `businesses/${BID}/sales/z`), sale('gone')));
});

// ---------------------------------------------------------------- business doc
test('business doc: settings need settings.edit, roster is server-only', async () => {
  const ref = (uid) => doc(as(uid), 'businesses', BID);
  await assertFails(updateDoc(ref('sam'), { 'settings.defaultTheya': true }));
  await assertSucceeds(updateDoc(ref('manager'), { 'settings.defaultTheya': true }));
  await assertFails(updateDoc(ref('manager'), { participantIds: ['x'] }));
  await assertFails(updateDoc(ref('owner'), { participantIds: ['x'] }));
  await assertFails(updateDoc(ref('manager'), { ownerId: 'manager' }));
  await assertFails(updateDoc(ref('sam'), { name: 'Mine' }));
});

test('business edits as the app uploads them pass even after the roster changed', async () => {
  // The server added someone since this device last fetched the business.
  await env.withSecurityRulesDisabled((ctx) =>
    updateDoc(doc(ctx.firestore(), 'businesses', BID), { participantIds: ['sam'] }));
  const edit = (uid, extra = {}) => setDoc(doc(as(uid), 'businesses', BID), {
    ownerId: 'owner', name: 'Shop 2', settings: { utcOffsetMinutes: 0 }, ...extra,
  }, { merge: true });
  // A stale cached roster gets the whole edit refused...
  await assertFails(edit('owner', { participantIds: [] }));
  // ...so the app leaves it out (BusinessModel.toMap).
  await assertSucceeds(edit('owner'));
  await assertSucceeds(edit('manager'));
});

// ---------------------------------------------------------------- activity
test('activity log: managers read, salesmen do not, nobody writes', async () => {
  const a = (uid, id = 'a1') => doc(as(uid), `businesses/${BID}/activity/${id}`);
  await assertSucceeds(getDoc(a('manager')));
  await assertSucceeds(getDoc(a('owner')));
  await assertFails(getDoc(a('sam')));
  await assertFails(setDoc(a('owner', 'fake'), { type: 'sale.created', actorId: 'sam' }));
  await assertFails(updateDoc(a('owner'), { actorId: 'manager' }));
  await assertFails(deleteDoc(a('manager')));
  await assertSucceeds(deleteDoc(a('owner')));
});

test('only the owner can mark the business as being deleted', async () => {
  const ref = (uid) => doc(as(uid), 'businesses', BID);
  await assertFails(updateDoc(ref('manager'), { deletedAt: serverTimestamp() }));
  await assertSucceeds(updateDoc(ref('owner'), { deletedAt: serverTimestamp() }));
});

test('event ledgers: the app lists its own by creatorId; others cannot', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'event_ledgers', 'L1'), { creatorId: 'sam', title: 'Trip' });
  });
  const mine = (uid, creator) =>
    getDocs(query(collection(as(uid), 'event_ledgers'), where('creatorId', '==', creator)));
  await assertSucceeds(mine('sam', 'sam'));
  await assertFails(mine('sara', 'sam'));
  await assertFails(getDocs(collection(as('sam'), 'event_ledgers')));
});

test('savings planner entries: only the planner creator reads and writes them', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'event_ledgers', 'P1'), { creatorId: 'sam', title: 'Bills', kind: 'savings' });
    await setDoc(doc(db, 'event_savings_entries', 'e1'), {
      eventId: 'P1', createdById: 'sam', title: 'Rent', amount: 5000,
    });
  });
  const entry = (uid, id = 'e1') => doc(as(uid), 'event_savings_entries', id);
  const fresh = (by, extra = {}) => ({
    id: 'e2', eventId: 'P1', createdById: by, title: 'Claude', amount: 5000, ...extra,
  });

  // Reading: one entry, and the list the app asks for.
  await assertSucceeds(getDoc(entry('sam')));
  await assertFails(getDoc(entry('sara')));
  const list = (uid) =>
    getDocs(query(collection(as(uid), 'event_savings_entries'), where('eventId', '==', 'P1')));
  await assertSucceeds(list('sam'));
  await assertFails(list('sara'));

  // Creating: as yourself, in your own planner, with a numeric amount.
  await assertSucceeds(setDoc(entry('sam', 'e2'), fresh('sam')));
  await assertFails(setDoc(entry('sam', 'e3'), fresh('sara')));
  await assertFails(setDoc(entry('sam', 'e3'), fresh('sam', { amount: '5000' })));
  await assertFails(setDoc(entry('sara', 'e3'), fresh('sara')));

  // Editing: can't move it to another planner or change who added it.
  await assertSucceeds(updateDoc(entry('sam'), { isDone: true, amount: 4500 }));
  await assertFails(updateDoc(entry('sam'), { eventId: 'P2' }));
  await assertFails(updateDoc(entry('sam'), { createdById: 'sara' }));
  await assertFails(updateDoc(entry('sara'), { isDone: false }));

  // Deleting: the creator, or an entry that never reached the cloud.
  await assertFails(deleteDoc(entry('sara')));
  await assertSucceeds(deleteDoc(entry('sam')));
  await assertSucceeds(deleteDoc(entry('sam', 'never-uploaded')));
});

test('a business that never reached the cloud can be looked up (to delete it cleanly)', async () => {
  await assertSucceeds(getDoc(doc(as('owner'), 'businesses', 'never-uploaded')));
  await assertFails(getDoc(doc(as('stranger'), 'businesses', BID)));
});

test('members can leave on their own; invitees and others cannot use that', async () => {
  await assertSucceeds(deleteDoc(doc(as('sam'), 'participants', `${BID}_sam`)));
  await assertSucceeds(deleteDoc(doc(as('manager'), 'participants', `${BID}_manager`)));
  // A pending invitee declines instead of deleting.
  await assertFails(deleteDoc(doc(as('pend'), 'participants', `${BID}_pend`)));
  // Leaving is only for yourself.
  await assertFails(deleteDoc(doc(as('sara'), 'participants', `${BID}_temp`)));
});

// ---------------------------------------------------------------- accounts

test('profiles: read one by id, never listed or queried', async () => {
  await assertSucceeds(getDoc(doc(as('sara'), 'users/sam')));
  const users = collection(as('sara'), 'users');
  await assertFails(getDocs(query(users, where('email', '==', 'sam@example.com'), limit(1))));
  await assertFails(getDocs(query(users, orderBy('email'), limit(1))));
  await assertFails(getDocs(users));
});

test('email lookup: one exact address at a time, server-written only', async () => {
  const db = as('sara');
  await assertSucceeds(getDoc(doc(db, 'userEmails/sam@example.com')));
  await assertSucceeds(getDoc(doc(db, 'userEmails/nobody@example.com')));
  await assertFails(getDocs(collection(db, 'userEmails')));
  await assertFails(setDoc(doc(db, 'userEmails/sara@example.com'), { uid: 'sara' }));
  await assertFails(setDoc(doc(db, 'userEmails/boss@example.com'), { uid: 'sara' }));
  await assertFails(deleteDoc(doc(db, 'userEmails/sam@example.com')));
});

test('unverified accounts: only their own profile', async () => {
  const db = asUnverified('newbie');
  // Sign-up writes the profile before the email is verified.
  await assertSucceeds(setDoc(doc(db, 'users/newbie'), { name: 'New', email: 'new@example.com' }));
  await assertSucceeds(getDoc(doc(db, 'users/newbie')));
  await assertSucceeds(updateDoc(doc(db, 'users/newbie'), { deviceTokens: [] }));

  await assertFails(getDoc(doc(db, 'users/sam')));
  await assertFails(getDoc(doc(db, 'userEmails/sam@example.com')));
  await assertFails(setDoc(doc(db, 'users/newbie/ledgers/l1'), { amount: 1 }));
  await assertFails(setDoc(doc(db, 'event_ledgers/e1'), { creatorId: 'newbie' }));
  await assertFails(setDoc(doc(db, 'businesses/b-new'), { ownerId: 'newbie', name: 'X' }));
});

test('unverified staff lose business access until verified', async () => {
  await assertFails(getDoc(doc(asUnverified('sam'), `businesses/${BID}/products/p1`)));
  await assertSucceeds(getDoc(doc(as('sam'), `businesses/${BID}/products/p1`)));
});

// ---------------------------------------------------------------- chats
const CHAT = 'owner_sam'; // ids sorted
const inDays = (d) => Timestamp.fromMillis(Date.now() + d * 86400e3);
const newChat = (by, extra = {}) => ({
  members: ['owner', 'sam'], businessId: BID, createdBy: by,
  createdAt: serverTimestamp(), retentionDays: 0, ...extra,
});
const textMsg = (id, by, extra = {}) => ({
  id, senderId: by, type: 'text', text: 'hi', createdAt: serverTimestamp(),
  updatedAt: serverTimestamp(), sentAt: Timestamp.now(), expireAt: inDays(30), ...extra,
});
// Every message update stamps updatedAt (phones sync from it).
const upd = (fields) => ({ ...fields, updatedAt: serverTimestamp() });
// What Firebase Storage gives for chats/{chat}/{id} in this project's bucket.
const BUCKET_URL = 'https://firebasestorage.googleapis.com/v0/b/sprint14-d3ab2.firebasestorage.app/o/';
const fileUrl = (id, chat = CHAT) =>
  `${BUCKET_URL}chats%2F${chat}%2F${id}?alt=media&token=0b1c2d3e-4f50-6172-8394-a5b6c7d8e9f0`;
async function seedChat() {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'chats', CHAT), {
      members: ['owner', 'sam'], businessId: BID, createdBy: 'owner',
      createdAt: Timestamp.now(), retentionDays: 30,
    });
    await setDoc(doc(db, `chats/${CHAT}/messages/old`), textMsg('old', 'sam', { createdAt: hoursAgo(2) }));
    await setDoc(doc(db, `chats/${CHAT}/messages/new`), textMsg('new', 'sam', { createdAt: hoursAgo(0) }));
    await setDoc(doc(db, `chats/${CHAT}/messages/stale`), textMsg('stale', 'sam', { createdAt: hoursAgo(49) }));
  });
}

test('chats: only two members of the same business can open one', async () => {
  // Disappearing messages start Off.
  await assertFails(setDoc(doc(as('sam'), 'chats', CHAT), newChat('sam', { retentionDays: 30 })));
  await assertSucceeds(setDoc(doc(as('sam'), 'chats', CHAT), newChat('sam')));
  // Not sorted, not me, someone outside the business, a pending invitee.
  await assertFails(setDoc(doc(as('sam'), 'chats', 'sam_owner'), newChat('sam', { members: ['sam', 'owner'] })));
  await assertFails(setDoc(doc(as('sara'), 'chats', CHAT), newChat('sara')));
  await assertFails(setDoc(doc(as('sam'), 'chats', 'outsider_sam'), newChat('sam', { members: ['outsider', 'sam'] })));
  await assertFails(setDoc(doc(as('pend'), 'chats', 'owner_pend'), newChat('pend', { members: ['owner', 'pend'] })));
  // Server-kept fields can't be planted.
  await assertFails(setDoc(doc(as('sam'), 'chats', CHAT), newChat('sam', { unread: { owner: 0 } })));
});

test('chats: only the two people read; each marks only their own side', async () => {
  await seedChat();
  await assertSucceeds(getDoc(doc(as('sam'), 'chats', CHAT)));
  await assertFails(getDoc(doc(as('sara'), 'chats', CHAT)));
  await assertSucceeds(getDocs(query(collection(as('sam'), 'chats'), where('members', 'array-contains', 'sam'))));
  await assertFails(getDocs(query(collection(as('sara'), 'chats'), where('members', 'array-contains', 'sam'))));
  await assertSucceeds(updateDoc(doc(as('sam'), 'chats', CHAT), { 'readAt.sam': serverTimestamp(), 'unread.sam': 0 }));
  await assertFails(updateDoc(doc(as('sam'), 'chats', CHAT), { 'unread.owner': 0 }));
  await assertFails(updateDoc(doc(as('sam'), 'chats', CHAT), { 'unread.sam': 5 }));
  await assertSucceeds(updateDoc(doc(as('owner'), 'chats', CHAT), { retentionDays: 7 }));
  await assertSucceeds(updateDoc(doc(as('owner'), 'chats', CHAT), { retentionDays: 0 }));
  await assertFails(updateDoc(doc(as('owner'), 'chats', CHAT), { retentionDays: 365 }));
  await assertFails(updateDoc(doc(as('owner'), 'chats', CHAT), { lastMessage: { text: 'x' } }));
  await assertSucceeds(updateDoc(doc(as('sam'), 'chats', CHAT), { mutedBy: ['sam'] }));
  await assertFails(updateDoc(doc(as('sam'), 'chats', CHAT), { mutedBy: ['sam', 'owner'] }));
  await assertFails(deleteDoc(doc(as('owner'), 'chats', CHAT)));
  // Server-kept sync markers.
  await assertFails(updateDoc(doc(as('sam'), 'chats', CHAT), { messageCount: 99 }));
  await assertFails(updateDoc(doc(as('sam'), 'chats', CHAT), { changedAt: serverTimestamp() }));
});

test('chats: "delivered up to" is my own, past, and only moves forward', async () => {
  await seedChat();
  const chat = (uid) => doc(as(uid), 'chats', CHAT);
  await assertSucceeds(updateDoc(chat('sam'), { 'deliveredAt.sam': hoursAgo(1) }));
  await assertSucceeds(updateDoc(chat('sam'), { 'deliveredAt.sam': serverTimestamp() }));
  // Backwards, the same again, someone else's, the future, not a time.
  await assertFails(updateDoc(chat('sam'), { 'deliveredAt.sam': hoursAgo(1) }));
  await assertFails(updateDoc(chat('owner'), { 'deliveredAt.sam': serverTimestamp() }));
  await assertFails(updateDoc(chat('owner'), { 'deliveredAt.owner': Timestamp.fromMillis(Date.now() + 3600e3) }));
  await assertFails(updateDoc(chat('owner'), { 'deliveredAt.owner': 5 }));
  await assertFails(updateDoc(chat('sara'), { 'deliveredAt.sara': serverTimestamp() }));
});

test('chats: a block stops both, and only the one who blocked ends it', async () => {
  await seedChat();
  const chat = (uid) => doc(as(uid), 'chats', CHAT);
  const message = (uid, id) => doc(as(uid), `chats/${CHAT}/messages/${id}`);
  const edit = { text: 'changed', editedAt: serverTimestamp(), updatedAt: serverTimestamp() };
  // Nobody blocks for someone else, or from outside the chat.
  await assertFails(updateDoc(chat('sam'), { blockedBy: ['owner'] }));
  await assertFails(updateDoc(chat('sara'), { blockedBy: ['sara'] }));
  await assertSucceeds(updateDoc(chat('sam'), { blockedBy: ['sam'] }));

  await assertFails(setDoc(message('owner', 'b1'), textMsg('b1', 'owner')));
  await assertFails(setDoc(message('sam', 'b2'), textMsg('b2', 'sam')));
  await assertFails(updateDoc(message('sam', 'new'), edit));
  await assertFails(updateDoc(chat('owner'), { retentionDays: 7 }));
  // Reading, marking read and deleting still work.
  await assertSucceeds(getDoc(message('owner', 'new')));
  await assertSucceeds(updateDoc(chat('owner'), { 'readAt.owner': serverTimestamp() }));

  // The other can't lift it, and can block too: both must then unblock.
  await assertFails(updateDoc(chat('owner'), { blockedBy: [] }));
  await assertSucceeds(updateDoc(chat('owner'), { blockedBy: ['sam', 'owner'] }));
  await assertSucceeds(updateDoc(chat('sam'), { blockedBy: ['owner'] }));
  await assertFails(setDoc(message('sam', 'b3'), textMsg('b3', 'sam')));
  await assertSucceeds(updateDoc(chat('owner'), { blockedBy: [] }));
  await assertSucceeds(setDoc(message('sam', 'b4'), textMsg('b4', 'sam')));
  await assertSucceeds(updateDoc(message('sam', 'new'), edit));
});

test('messages: the largest replies stay within the limit on rule checks', async () => {
  await seedChat();
  await assertSucceeds(updateDoc(doc(as('sam'), 'chats', CHAT), { blockedBy: ['sam'] }));
  await assertSucceeds(updateDoc(doc(as('sam'), 'chats', CHAT), { blockedBy: [] }));
  const media = (id) => ({ path: `chats/${CHAT}/${id}`, url: fileUrl(id) });
  const size = { width: 960, height: 540 };
  const kinds = {
    image: { text: 'Look', album: 'a1', image: (id) => ({ ...media(id), ...size, thumb: 'abc' }) },
    voice: { text: '', voice: (id) => ({ ...media(id), durationMs: 4200, waveform: Array(64).fill(9) }) },
    video: { text: 'Look', video: (id) => ({ ...media(id), ...size, durationMs: 4200, poster: 'abc' }) },
    file: { text: '', file: (id) => ({ ...media(id), name: 'Prices.xlsx', size: 2048 }) },
  };
  for (const [type, { [type]: content, ...rest }] of Object.entries(kinds)) {
    const id = `big-${type}`;
    const expireAt = inDays(7);
    await assertSucceeds(setDoc(doc(as('owner'), `chats/${CHAT}/messages/${id}`), textMsg(id, 'owner', {
      type, ...rest, [type]: content(id), expireAt, disappearAt: expireAt,
      replyTo: { messageId: 'p9', senderId: 'sam', type: 'image', text: 'Photo', thumb: 'abc', url: fileUrl('p9') },
    })));
  }
});

test('messages: members send as themselves, with a bounded expiry', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  await assertSucceeds(setDoc(doc(as('owner'), col, 'm1'), textMsg('m1', 'owner')));
  await assertFails(setDoc(doc(as('owner'), col, 'm2'), textMsg('m2', 'sam')));
  await assertFails(setDoc(doc(as('sara'), col, 'm3'), textMsg('m3', 'sara')));
  await assertFails(setDoc(doc(as('owner'), col, 'm4'), textMsg('m4', 'owner', { expireAt: inDays(90) })));
  await assertFails(setDoc(doc(as('owner'), col, 'm5'), textMsg('m5', 'owner', { text: '' })));
  await assertSucceeds(setDoc(doc(as('owner'), col, 'm6'), {
    ...textMsg('m6', 'owner'), type: 'system', text: '', event: 'retention', days: 7,
  }));
  await assertSucceeds(setDoc(doc(as('owner'), col, 'm6off'), {
    ...textMsg('m6off', 'owner'), type: 'system', text: '', event: 'retention', days: 0,
  }));
  // Disappearing: it goes from the phones when it goes from the server.
  const week = inDays(7);
  await assertSucceeds(setDoc(doc(as('owner'), col, 'd1'), textMsg('d1', 'owner', { expireAt: week, disappearAt: week })));
  await assertFails(setDoc(doc(as('owner'), col, 'd2'), textMsg('d2', 'owner', { expireAt: week, disappearAt: inDays(30) })));
  // And can't be changed after.
  await assertFails(updateDoc(doc(as('owner'), col, 'd1'), upd({ disappearAt: inDays(1) })));
  // Only the known system notes; updatedAt is the server's time.
  await assertFails(setDoc(doc(as('owner'), col, 'm8'), {
    ...textMsg('m8', 'owner'), type: 'system', text: '', event: 'cleared',
  }));
  await assertFails(setDoc(doc(as('owner'), col, 'm9'), textMsg('m9', 'owner', { updatedAt: Timestamp.now() })));
  const { updatedAt, ...noStamp } = textMsg('m10', 'owner');
  await assertFails(setDoc(doc(as('owner'), col, 'm10'), noStamp));
  await assertSucceeds(setDoc(doc(as('owner'), col, 'm7'), {
    ...textMsg('m7', 'owner'), type: 'product', text: '',
    product: { productId: 'p1', businessId: BID, title: 'Shirt', price: 10 },
  }));
  await assertFails(getDoc(doc(as('sara'), col, 'new')));
  await assertSucceeds(getDoc(doc(as('owner'), col, 'new')));
});

test('messages: a photo points at its own file in this chat', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  const photo = (id, extra = {}) => ({
    ...textMsg(id, 'owner'), type: 'image', text: '',
    image: { path: `chats/${CHAT}/${id}`, url: fileUrl(id), width: 1280, height: 960, thumb: 'abc', ...extra },
  });
  await assertSucceeds(setDoc(doc(as('owner'), col, 'p1'), photo('p1')));
  await assertSucceeds(setDoc(doc(as('owner'), col, 'p2'), { ...photo('p2'), text: 'a caption' }));
  await assertSucceeds(setDoc(doc(as('owner'), col, 'p7'), { ...photo('p7'), album: 'a1' }));
  // Only photos belong to an album.
  await assertFails(setDoc(doc(as('owner'), col, 't1'), { ...textMsg('t1', 'owner'), album: 'a1' }));
  // Another message's file, another chat's file, or extra fields.
  await assertFails(setDoc(doc(as('owner'), col, 'p3'), photo('p3', { path: `chats/${CHAT}/p1` })));
  await assertFails(setDoc(doc(as('owner'), col, 'p4'), photo('p4', { path: 'chats/a_b/p4' })));
  await assertFails(setDoc(doc(as('owner'), col, 'p5'), photo('p5', { cost: 1 })));
  await assertFails(setDoc(doc(as('owner'), col, 'p6'), { ...photo('p6'), image: null }));
  // Delete for everyone removes the photo.
  await assertFails(updateDoc(doc(as('owner'), col, 'p1'), upd({ deletedAt: serverTimestamp(), text: '' })));
  await assertSucceeds(updateDoc(doc(as('owner'), col, 'p1'), upd({
    deletedAt: serverTimestamp(), text: '', image: deleteField(),
  })));
});

test('messages: edit own within an hour, delete own within 2 days', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  await assertSucceeds(updateDoc(doc(as('sam'), col, 'new'), upd({ text: 'fixed', editedAt: serverTimestamp() })));
  // Without the updatedAt stamp: refused.
  await assertFails(updateDoc(doc(as('sam'), col, 'new'), { text: 'fixed2', editedAt: serverTimestamp() }));
  await assertFails(updateDoc(doc(as('sam'), col, 'old'), upd({ text: 'late', editedAt: serverTimestamp() })));
  await assertFails(updateDoc(doc(as('owner'), col, 'new'), upd({ text: 'not mine', editedAt: serverTimestamp() })));
  await assertFails(updateDoc(doc(as('owner'), col, 'old'), upd({ deletedAt: serverTimestamp(), text: '' })));
  await assertSucceeds(updateDoc(doc(as('sam'), col, 'old'), upd({ deletedAt: serverTimestamp(), text: '' })));
  await assertFails(updateDoc(doc(as('sam'), col, 'old'), upd({ text: 'back', editedAt: serverTimestamp() })));
  // Older than 2 days: too late to delete for everyone.
  await assertFails(updateDoc(doc(as('sam'), col, 'stale'), upd({ deletedAt: serverTimestamp(), text: '' })));
  // "Delete for me" lives on the phone now.
  await assertFails(updateDoc(doc(as('owner'), col, 'new'), upd({ hiddenFor: ['owner'] })));
  // Nobody deletes messages directly.
  await assertFails(deleteDoc(doc(as('sara'), col, 'new')));
  await assertFails(deleteDoc(doc(as('owner'), col, 'new')));
  await assertFails(deleteDoc(doc(as('sam'), col, 'new')));
});

test('voice notes: own file, bounded length, played once by the other', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  const voice = (id, extra = {}) => ({
    ...textMsg(id, 'owner'), type: 'voice', text: '',
    voice: { path: `chats/${CHAT}/${id}`, url: fileUrl(id), durationMs: 4200, waveform: [3, 9, 20], ...extra },
  });
  await assertSucceeds(setDoc(doc(as('owner'), col, 'v1'), voice('v1')));
  await assertFails(setDoc(doc(as('owner'), col, 'v2'), voice('v2', { durationMs: 700000 })));
  await assertFails(setDoc(doc(as('owner'), col, 'v3'), voice('v3', { path: `chats/${CHAT}/v1` })));
  await assertFails(setDoc(doc(as('owner'), col, 'v4'), voice('v4', { waveform: Array(65).fill(1) })));
  // Played: by the other person only, once.
  await assertFails(updateDoc(doc(as('owner'), col, 'v1'), upd({ playedAt: serverTimestamp() })));
  await assertSucceeds(updateDoc(doc(as('sam'), col, 'v1'), upd({ playedAt: serverTimestamp() })));
  await assertFails(updateDoc(doc(as('sam'), col, 'v1'), upd({ playedAt: serverTimestamp() })));
  await assertFails(updateDoc(doc(as('sam'), col, 'new'), upd({ playedAt: serverTimestamp() }))); // not a voice note
  // Delete for everyone removes the recording.
  await assertSucceeds(updateDoc(doc(as('owner'), col, 'v1'), upd({
    deletedAt: serverTimestamp(), text: '', voice: deleteField(),
  })));
});

test('videos: own file, bounded length and poster', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  const video = (id, extra = {}) => ({
    ...textMsg(id, 'owner'), type: 'video', text: 'Look',
    video: {
      path: `chats/${CHAT}/${id}`, url: fileUrl(id), width: 960, height: 540,
      durationMs: 42000, poster: 'abc', ...extra,
    },
  });
  await assertSucceeds(setDoc(doc(as('owner'), col, 'm1'), video('m1')));
  await assertFails(setDoc(doc(as('owner'), col, 'm2'), video('m2', { durationMs: 700000 })));
  await assertFails(setDoc(doc(as('owner'), col, 'm3'), video('m3', { path: `chats/${CHAT}/m1` })));
  await assertFails(setDoc(doc(as('owner'), col, 'm4'), video('m4', { poster: 'x'.repeat(40000) })));
  await assertFails(setDoc(doc(as('owner'), col, 'm5'), video('m5', { width: 0 })));
  await assertFails(setDoc(doc(as('owner'), col, 'm6'), { ...video('m6'), album: 'a1' }));
  // Delete for everyone removes the video.
  await assertFails(updateDoc(doc(as('owner'), col, 'm1'), upd({
    deletedAt: serverTimestamp(), text: '',
  })));
  await assertSucceeds(updateDoc(doc(as('owner'), col, 'm1'), upd({
    deletedAt: serverTimestamp(), text: '', video: deleteField(),
  })));
});

test('documents: own file, known kinds, at most 25 MB', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  const file = (id, extra = {}) => ({
    ...textMsg(id, 'owner'), type: 'file', text: '',
    file: { path: `chats/${CHAT}/${id}`, url: fileUrl(id), name: 'Price list.XLSX', size: 2048, ...extra },
  });
  await assertSucceeds(setDoc(doc(as('owner'), col, 'd1'), file('d1')));
  await assertFails(setDoc(doc(as('owner'), col, 'd2'), file('d2', { name: 'setup.apk' })));
  await assertFails(setDoc(doc(as('owner'), col, 'd3'), file('d3', { name: 'pdf' })));
  await assertFails(setDoc(doc(as('owner'), col, 'd4'), file('d4', { size: 26 * 1024 * 1024 })));
  await assertFails(setDoc(doc(as('owner'), col, 'd5'), file('d5', { path: `chats/${CHAT}/d1` })));
  await assertFails(setDoc(doc(as('owner'), col, 'd6'), { ...file('d6'), text: 'hi' }));
  await assertSucceeds(updateDoc(doc(as('owner'), col, 'd1'), upd({
    deletedAt: serverTimestamp(), text: '', file: deleteField(),
  })));
});

test('the Claude connector\'s sign-ins and change log are closed to the app', async () => {
  for (const path of ['mcpAuth/AccessToken_x', 'mcpChanges/owner1', 'mcpChanges/owner1/entries/e1']) {
    const ref = doc(as('owner1'), path);
    await assertFails(getDoc(ref));
    await assertFails(setDoc(ref, { a: 1 }));
  }
});

test('media addresses: only this chat\'s own file in this project\'s bucket', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  const photo = (id, url) => ({
    ...textMsg(id, 'owner'), type: 'image', text: '',
    image: { path: `chats/${CHAT}/${id}`, url, width: 4, height: 3, thumb: '' },
  });
  await assertSucceeds(setDoc(doc(as('owner'), col, 'u1'), photo('u1', fileUrl('u1'))));
  // Anywhere else, another message's file, another chat, another bucket.
  await assertFails(setDoc(doc(as('owner'), col, 'u2'), photo('u2', 'https://tracker.example/p.gif')));
  await assertFails(setDoc(doc(as('owner'), col, 'u3'), photo('u3', fileUrl('u1'))));
  await assertFails(setDoc(doc(as('owner'), col, 'u4'), photo('u4', fileUrl('u4', 'a_b'))));
  await assertFails(setDoc(doc(as('owner'), col, 'u5'), photo('u5', fileUrl('u5').replace('sprint14-d3ab2', 'evil'))));
  await assertFails(setDoc(doc(as('owner'), col, 'u6'), photo('u6', `${fileUrl('u6')}&x=1`)));
  // Message ids are plain (no pattern characters).
  await assertFails(setDoc(doc(as('owner'), col, 'u.*'), textMsg('u.*', 'owner')));
});

test('replies: a checked copy of the quoted message', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  const reply = (id, replyTo) => textMsg(id, 'owner', { replyTo });
  const quote = { messageId: 'new', senderId: 'sam', type: 'text', text: 'hi' };
  await assertSucceeds(setDoc(doc(as('owner'), col, 'r1'), reply('r1', quote)));
  await assertSucceeds(setDoc(doc(as('owner'), col, 'r2'), reply('r2', {
    ...quote, messageId: 'p9', type: 'image', text: 'Photo', thumb: 'abc', url: fileUrl('p9'),
  })));
  // A quoted photo's address follows the same rule as a photo's.
  await assertFails(setDoc(doc(as('owner'), col, 'r3'), reply('r3', {
    ...quote, type: 'image', url: 'https://tracker.example/p.gif',
  })));
  await assertFails(setDoc(doc(as('owner'), col, 'r4'), reply('r4', { ...quote, senderId: 'sara' })));
  await assertFails(setDoc(doc(as('owner'), col, 'r5'), reply('r5', { ...quote, text: 'x'.repeat(201) })));
  await assertFails(setDoc(doc(as('owner'), col, 'r6'), reply('r6', { ...quote, extra: 1 })));
  await assertFails(setDoc(doc(as('owner'), col, 'r7'), reply('r7', { messageId: 'new' })));
  await assertFails(setDoc(doc(as('owner'), col, 'r8'), reply('r8', { ...quote, thumb: 'x'.repeat(40000) })));
});

test('products: only the shared fields, bounded', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  const shared = (id, product) => ({ ...textMsg(id, 'owner'), type: 'product', text: '', product });
  const full = {
    productId: 'p1', businessId: BID, businessName: 'Shop', title: 'Shirt', price: 12.5,
    currency: 'PKR', unitType: 'pcs', classification: 'Clothes',
  };
  await assertSucceeds(setDoc(doc(as('owner'), col, 'g1'), shared('g1', full)));
  await assertFails(setDoc(doc(as('owner'), col, 'g2'), shared('g2', { ...full, cost: 5 })));
  await assertFails(setDoc(doc(as('owner'), col, 'g3'), shared('g3', { ...full, title: '' })));
  await assertFails(setDoc(doc(as('owner'), col, 'g4'), shared('g4', { ...full, price: '12' })));
  await assertFails(setDoc(doc(as('owner'), col, 'g5'), shared('g5', { ...full, unitType: 'x'.repeat(41) })));
  await assertFails(setDoc(doc(as('owner'), col, 'g6'), shared('g6', null)));
});

test('expiry: measured from the sender\'s own clock', async () => {
  await seedChat();
  const col = `chats/${CHAT}/messages`;
  // A phone 3 days fast still sends a 30-day message.
  await assertSucceeds(setDoc(doc(as('owner'), col, 'e1'), textMsg('e1', 'owner', {
    sentAt: inDays(3), expireAt: inDays(33),
  })));
  // Longer than 31 days after sending, before sending, or a far-future clock.
  await assertFails(setDoc(doc(as('owner'), col, 'e2'), textMsg('e2', 'owner', {
    sentAt: inDays(0), expireAt: inDays(32),
  })));
  await assertFails(setDoc(doc(as('owner'), col, 'e3'), textMsg('e3', 'owner', {
    sentAt: inDays(0), expireAt: inDays(-1),
  })));
  await assertFails(setDoc(doc(as('owner'), col, 'e4'), textMsg('e4', 'owner', {
    sentAt: inDays(40), expireAt: inDays(41),
  })));
  await assertFails(setDoc(doc(as('owner'), col, 'e5'), textMsg('e5', 'owner', { sentAt: null })));
});

test('typing stamps: my own, fresh, or removed', async () => {
  await seedChat();
  await assertSucceeds(updateDoc(doc(as('sam'), 'chats', CHAT), { 'typing.sam': serverTimestamp() }));
  await assertSucceeds(updateDoc(doc(as('sam'), 'chats', CHAT), { 'typing.sam': deleteField() }));
  await assertFails(updateDoc(doc(as('sam'), 'chats', CHAT), { 'typing.owner': serverTimestamp() }));
  await assertFails(updateDoc(doc(as('sam'), 'chats', CHAT), { 'typing.sam': Timestamp.now() }));
});

test('presence: write only my own; read by people I chat with', async () => {
  await seedChat();
  const mine = { online: true, lastActiveAt: serverTimestamp() };
  await assertSucceeds(setDoc(doc(as('sam'), 'presence/sam'), mine));
  await assertFails(setDoc(doc(as('sam'), 'presence/sara'), mine));
  await assertFails(setDoc(doc(as('sam'), 'presence/sam'), { ...mine, name: 'x' }));
  await assertSucceeds(getDoc(doc(as('sam'), 'presence/sam')));
  await assertSucceeds(getDoc(doc(as('owner'), 'presence/sam'))); // chat owner_sam
  await assertFails(getDoc(doc(as('sara'), 'presence/sam'))); // no chat
  await assertFails(getDocs(collection(as('sara'), 'presence')));
});

// ---------------------------------------------------------------- calls
async function seedCall() {
  await seedChat();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'calls/call1'), {
      chatId: CHAT, members: ['owner', 'sam'], callerId: 'owner', calleeId: 'sam',
      type: 'audio', state: 'ringing', createdAt: Timestamp.now(),
    });
    await setDoc(doc(db, 'callLocks/sam'), { callId: 'call1', at: Timestamp.now() });
    // The server's chat entry for an earlier call.
    await setDoc(doc(db, `chats/${CHAT}/messages/call0`), {
      id: 'call0', senderId: 'owner', type: 'call', text: '',
      call: { callId: 'call0', callType: 'audio', outcome: 'completed', durationMs: 5000 },
      createdAt: Timestamp.now(), updatedAt: Timestamp.now(), sentAt: Timestamp.now(), expireAt: inDays(30),
    });
  });
}

test('calls: only its two people read it; nobody writes calls or locks', async () => {
  await seedCall();
  await assertSucceeds(getDoc(doc(as('owner'), 'calls/call1')));
  await assertSucceeds(getDoc(doc(as('sam'), 'calls/call1')));
  await assertFails(getDoc(doc(as('sara'), 'calls/call1')));
  await assertFails(getDoc(doc(asUnverified('sam'), 'calls/call1')));
  // Watching a call that isn't there yet is fine.
  await assertSucceeds(getDoc(doc(as('sam'), 'calls/nothing')));
  await assertSucceeds(getDocs(query(collection(as('sam'), 'calls'), where('members', 'array-contains', 'sam'))));
  await assertFails(getDocs(collection(as('sam'), 'calls')));

  await assertFails(updateDoc(doc(as('sam'), 'calls/call1'), { state: 'accepted' }));
  await assertFails(updateDoc(doc(as('owner'), 'calls/call1'), { state: 'ended' }));
  await assertFails(setDoc(doc(as('owner'), 'calls/call2'), {
    chatId: CHAT, members: ['owner', 'sam'], callerId: 'owner', calleeId: 'sam', state: 'ringing',
  }));
  await assertFails(deleteDoc(doc(as('owner'), 'calls/call1')));
  await assertFails(getDoc(doc(as('sam'), 'callLocks/sam')));
  await assertFails(setDoc(doc(as('sam'), 'callLocks/sam'), { callId: 'x' }));
  await assertFails(deleteDoc(doc(as('sam'), 'callLocks/sam')));
});

test('call entries: only the server writes them; nobody deletes one for everyone', async () => {
  await seedCall();
  const col = `chats/${CHAT}/messages`;
  await assertFails(setDoc(doc(as('owner'), col, 'fake1'), textMsg('fake1', 'owner', {
    type: 'call', text: '', call: { callId: 'x', outcome: 'completed', durationMs: 999999 },
  })));
  await assertSucceeds(getDoc(doc(as('sam'), col, 'call0')));
  await assertFails(updateDoc(doc(as('owner'), col, 'call0'), upd({ deletedAt: serverTimestamp() })));
  await assertFails(updateDoc(doc(as('owner'), col, 'call0'), upd({ 'call.durationMs': 1 })));
});

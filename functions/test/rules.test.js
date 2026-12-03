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
    await member('temp', 'salesman', {
      grants: {
        'products.manage': { grantedBy: 'owner', grantedAt: hoursAgo(1), expiresAt: Timestamp.fromMillis(Date.now() + 3600e3) },
        'sales.edit': { grantedBy: 'owner', grantedAt: hoursAgo(9), expiresAt: hoursAgo(1) },
      },
    });

    await setDoc(doc(db, `businesses/${BID}/products/p1`), { title: 'Shirt', currentStock: 5 });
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

const as = (uid) => env.authenticatedContext(uid).firestore();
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
test('invites: only into roles ranked below me', async () => {
  const invite = (actor, uid, role) =>
    setDoc(doc(as(actor), 'participants', `${BID}_${uid}`), {
      businessId: BID, userId: uid, role, isActive: true,
    });
  await assertSucceeds(invite('manager', 'new1', 'salesman'));
  await assertFails(invite('manager', 'new2', 'manager'));
  await assertSucceeds(invite('owner', 'new3', 'manager'));
  await assertFails(invite('sam', 'new4', 'salesman'));
  await assertFails(invite('owner', 'new5', 'owner'));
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
test('business doc: settings need settings.edit, roster needs a team permission', async () => {
  const ref = (uid) => doc(as(uid), 'businesses', BID);
  await assertFails(updateDoc(ref('sam'), { 'settings.defaultTheya': true }));
  await assertSucceeds(updateDoc(ref('manager'), { 'settings.defaultTheya': true }));
  await assertSucceeds(updateDoc(ref('manager'), { participantIds: ['x'] }));
  await assertFails(updateDoc(ref('manager'), { ownerId: 'manager' }));
  await assertFails(updateDoc(ref('sam'), { name: 'Mine' }));
});

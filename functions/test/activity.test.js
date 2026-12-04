const { test } = require('node:test');
const assert = require('node:assert');
const { activityEntries } = require('../src/activity');

const ctx = { currency: 'PKR', memberName: 'Sara', now: Date.UTC(2026, 11, 4, 12) };
const summaries = (list) => list.map((e) => `${e.category}|${e.type}|${e.summary}`);

test('sales: created, edited, deleted with amount and items', () => {
  const sale = {
    soldAtPrice: 1200,
    items: [{ title: 'Shirt' }, { title: 'Trouser' }, { title: 'Cap' }, { title: 'Belt' }],
  };
  assert.deepStrictEqual(summaries(activityEntries('sale', null, sale, 's1', ctx)), [
    'sales|sale.created|recorded a sale of PKR 1,200 — Shirt, Trouser +2 more',
  ]);
  assert.deepStrictEqual(
    summaries(activityEntries('sale', sale, { ...sale, soldAtPrice: 1000 }, 's1', ctx)),
    ['sales|sale.edited|edited a sale: PKR 1,200 → PKR 1,000'],
  );
  assert.deepStrictEqual(summaries(activityEntries('sale', sale, null, 's1', ctx)), [
    'sales|sale.deleted|deleted a sale of PKR 1,200 — Shirt, Trouser +2 more',
  ]);
});

test('sales: bookkeeping-only writes are not logged, profit never appears', () => {
  const sale = { soldAtPrice: 500, items: [{ title: 'Shirt' }] };
  assert.deepStrictEqual(
    activityEntries('sale', sale, { ...sale, stockByServer: true, updatedAt: 'x' }, 's', ctx),
    [],
  );
  const text = JSON.stringify(activityEntries('sale', null, { ...sale, profit: 99 }, 's', ctx));
  assert.ok(!text.includes('99'));
});

test('expenses: amount and category', () => {
  const e = { amount: 500, category: 'Rent' };
  assert.deepStrictEqual(summaries(activityEntries('expense', null, e, 'e', ctx)), [
    'expenses|expense.created|added an expense of PKR 500 — Rent',
  ]);
  assert.deepStrictEqual(
    summaries(activityEntries('expense', e, { ...e, amount: 650 }, 'e', ctx)),
    ['expenses|expense.edited|edited an expense (Rent): PKR 500 → PKR 650'],
  );
});

test('products: edits and stock adjustments are separate entries', () => {
  const p = { title: 'Shirt', msrpPrice: 500, currentStock: 5, lastStockAdjustmentId: 'a1' };
  const after = { ...p, msrpPrice: 600, currentStock: 8, lastStockAdjustmentId: 'a2' };
  assert.deepStrictEqual(summaries(activityEntries('product', p, after, 'p', ctx)), [
    'products|product.edited|edited product Shirt (price PKR 500 → PKR 600)',
    'products|product.stockAdjusted|adjusted stock of Shirt: 5 → 8',
  ]);
  // Stock moved by a sale (same adjustment id) is not a person's edit.
  assert.deepStrictEqual(activityEntries('product', p, { ...p, currentStock: 3 }, 'p', ctx), []);
});

test('team: invite lifecycle, roles, suspension and permissions', () => {
  const invited = { userId: 'u', role: 'salesman', status: 'invited', isActive: true };
  const active = { ...invited, status: 'active' };
  const run = (b, a) => summaries(activityEntries('participant', b, a, 'b_u', ctx));
  assert.deepStrictEqual(run(null, invited), ['team|team.invited|invited Sara as Salesman']);
  assert.deepStrictEqual(run(invited, active), ['team|team.joined|joined as Salesman']);
  assert.deepStrictEqual(run(invited, null), ["team|team.inviteWithdrawn|withdrew Sara's invite"]);
  assert.deepStrictEqual(run(active, null), ['team|team.removed|removed Sara from the team']);
  assert.deepStrictEqual(
    summaries(activityEntries('participant', active, null, 'b_u', { ...ctx, actorId: 'u' })),
    ['team|team.left|left the team'],
  );
  assert.deepStrictEqual(run(active, { ...active, role: 'manager', isActive: false }), [
    "team|team.roleChanged|changed Sara's role to Manager",
    'team|team.suspended|suspended Sara',
  ]);
  const grant = { grantedBy: 'o', expiresAt: { toMillis: () => ctx.now + 5 * 3600e3 } };
  assert.deepStrictEqual(run(active, { ...active, grants: { 'products.manage': grant } }), [
    'team|team.permissionGranted|gave Sara "Manage products and stock" for 5 hours',
  ]);
});

test('business: settings and details', () => {
  const b = { name: 'Shop', settings: { defaultTheya: false, utcOffsetMinutes: 300 } };
  assert.deepStrictEqual(
    summaries(activityEntries('business', b, { ...b, settings: { defaultTheya: true, utcOffsetMinutes: 0 } }, 'b', ctx)),
    ['business|business.settings|changed default category, time zone'],
  );
  assert.deepStrictEqual(
    summaries(activityEntries('business', b, { ...b, name: 'New Shop' }, 'b', ctx)),
    ['business|business.edited|renamed the business from Shop to New Shop'],
  );
  // Roster changes (made by the server) are not business edits.
  assert.deepStrictEqual(activityEntries('business', b, { ...b, participantIds: ['x'] }, 'b', ctx), []);
});

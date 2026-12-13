const { test } = require('node:test');
const assert = require('node:assert');
const { teamEvents, notificationText } = require('../src/teamEvents');

const kinds = (p) => p.notify.map((n) => `${n.to}:${n.kind}`);
const invited = { status: 'invited', role: 'salesman', isActive: true, invitedBy: 'o' };
const active = { ...invited, status: 'active' };

test('new invite notifies member and inviter, roster untouched', () => {
  const p = teamEvents(null, invited);
  assert.deepStrictEqual(kinds(p), ['member:team.invite', 'inviter:team.inviteSent']);
  assert.strictEqual(p.inviteStatus, 'pending');
  assert.strictEqual(p.roster, null);
});

test('accepting adds to roster and tells the inviter', () => {
  const p = teamEvents(invited, active);
  assert.deepStrictEqual(kinds(p), ['inviter:team.inviteAccepted']);
  assert.strictEqual(p.inviteStatus, 'accepted');
  assert.strictEqual(p.roster, 'add');
});

test('declining tells the inviter, no roster change', () => {
  const p = teamEvents(invited, { ...invited, status: 'declined' });
  assert.deepStrictEqual(kinds(p), ['inviter:team.inviteDeclined']);
  assert.strictEqual(p.roster, null);
});

test('inviting again after a decline is a fresh invite', () => {
  const p = teamEvents({ ...invited, status: 'declined' }, invited);
  assert.deepStrictEqual(kinds(p), ['member:team.invite', 'inviter:team.inviteSent']);
});

test('cancelling a pending invite only updates its notification', () => {
  const p = teamEvents(invited, null);
  assert.deepStrictEqual(p.notify, []);
  assert.strictEqual(p.inviteStatus, 'cancelled');
  assert.strictEqual(p.roster, null);
});

test('removing an active member notifies them and leaves the roster', () => {
  const p = teamEvents(active, null);
  assert.deepStrictEqual(kinds(p), ['member:team.removed']);
  assert.strictEqual(p.roster, 'remove');
});

test('a member leaving on their own tells the owner and managers, not themselves', () => {
  const member = { ...active, userId: 'u' };
  const p = teamEvents(member, null, Date.now(), 'u');
  assert.deepStrictEqual(kinds(p), ['managers:team.memberLeft']);
  assert.strictEqual(p.roster, 'remove');
  // Removed by someone else: as before.
  assert.deepStrictEqual(kinds(teamEvents(member, null, Date.now(), 'o')), ['member:team.removed']);
  assert.match(notificationText('team.memberLeft', { businessName: 'Shop', memberName: 'Sara' }).body,
    /Sara left Shop/);
});

test('docs without status count as active (legacy members)', () => {
  const legacy = { role: 'salesman', isActive: true };
  assert.deepStrictEqual(kinds(teamEvents(legacy, { ...legacy, role: 'manager' })), [
    'member:team.roleChanged',
  ]);
  assert.strictEqual(teamEvents(legacy, null).roster, 'remove');
});

test('role change and suspension are reported together', () => {
  const p = teamEvents(active, { ...active, role: 'manager', isActive: false });
  assert.deepStrictEqual(kinds(p), ['member:team.roleChanged', 'member:team.suspended']);
  assert.deepStrictEqual(kinds(teamEvents({ ...active, isActive: false }, active)), [
    'member:team.restored',
  ]);
});

const NOW = Date.UTC(2026, 11, 4, 12);
const at = (h) => ({ toMillis: () => NOW + h * 3600e3 });
const grant = (h) => ({ grantedBy: 'o', expiresAt: h == null ? null : at(h) });

test('giving extra permissions notifies the member, one each', () => {
  const p = teamEvents(active, {
    ...active, grants: { 'products.manage': grant(5), 'sales.edit': grant(null) },
  }, NOW);
  assert.deepStrictEqual(p.notify, [
    { kind: 'team.permissionGranted', to: 'member', permission: 'products.manage', expiresAt: NOW + 5 * 3600e3 },
    { kind: 'team.permissionGranted', to: 'member', permission: 'sales.edit', expiresAt: null },
  ]);
  assert.strictEqual(p.roster, null);
});

test('extending a grant re-notifies; unchanged grants do not', () => {
  const before = { ...active, grants: { 'products.manage': grant(5) } };
  assert.strictEqual(teamEvents(before, { ...before }, NOW).notify.length, 0);
  const extended = teamEvents(before, { ...active, grants: { 'products.manage': grant(24) } }, NOW);
  assert.deepStrictEqual(extended.notify.map((n) => n.kind), ['team.permissionGranted']);
});

test('revoking notifies; clearing an expired grant does not', () => {
  const before = { ...active, grants: { 'products.manage': grant(5), 'sales.edit': grant(-1) } };
  const p = teamEvents(before, { ...active, grants: {} }, NOW);
  assert.deepStrictEqual(p.notify, [
    { kind: 'team.permissionRevoked', to: 'member', permission: 'products.manage' },
  ]);
});

test('grant texts name the permission and how long', () => {
  const c = { businessName: 'Shop', permission: 'products.manage', now: NOW };
  assert.strictEqual(
    notificationText('team.permissionGranted', { ...c, expiresAt: NOW + 5 * 3600e3 }).body,
    'You can now: Manage products and stock for 5 hours.',
  );
  assert.strictEqual(
    notificationText('team.permissionGranted', { ...c, expiresAt: NOW + 72 * 3600e3 }).body,
    'You can now: Manage products and stock for 3 days.',
  );
  assert.strictEqual(
    notificationText('team.permissionGranted', { ...c, expiresAt: null }).body,
    'You can now: Manage products and stock.',
  );
  assert.strictEqual(
    notificationText('team.permissionRevoked', c).body,
    'You can no longer: Manage products and stock.',
  );
});

test('texts name the people, business and role', () => {
  const c = { businessName: 'Ali Cloth', memberName: 'Sara', inviterName: 'Ahmed', role: 'admin' };
  assert.strictEqual(
    notificationText('team.invite', c).body,
    'Ahmed invited you to join Ali Cloth as Manager.',
  );
  assert.strictEqual(
    notificationText('team.inviteSent', c).body,
    'You invited Sara to join Ali Cloth as Manager.',
  );
});

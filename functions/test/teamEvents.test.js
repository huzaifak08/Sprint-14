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

test('grant-only changes notify nobody (handled in step 5)', () => {
  const p = teamEvents(active, { ...active, grants: { 'products.manage': {} } });
  assert.deepStrictEqual(p, { notify: [], inviteStatus: null, roster: null });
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

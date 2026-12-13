/**
 * What a change to a participants/{businessId_userId} doc means for
 * notifications and the business roster. Pure: no Firestore access, so it
 * is unit-tested directly.
 *
 * A participant's status is 'invited' -> 'active' or 'declined'. Docs
 * written before invites existed have no status and count as active.
 */

const ROLE_LABELS = { owner: 'Owner', manager: 'Manager', admin: 'Manager', salesman: 'Salesman' };

// Labels for permissions that can be given as extras, used in notification
// text. Mirrors lib/permissions/permission.dart; the Dart test
// test/permissions/rules_sync_test.dart fails if a grantable one is missing.
const PERMISSION_LABELS = {
  // BEGIN permission labels
  'business.edit': 'Edit business details',
  'settings.edit': 'Change business settings',
  'team.view': 'See the team',
  'team.invite': 'Invite team members',
  'team.manage': 'Manage team members',
  'team.grant': 'Give extra permissions',
  'products.view': 'See products and stock',
  'products.manage': 'Manage products and stock',
  'sales.create': 'Record sales',
  'sales.edit': 'Edit sales',
  'sales.deleteAny': 'Delete any sale',
  'sales.deleteOwn': 'Delete own sales (same day)',
  'sales.viewProfit': 'See cost and profit',
  'expenses.view': 'See expenses',
  'expenses.create': 'Add expenses',
  'expenses.edit': 'Edit expenses',
  'expenses.deleteAny': 'Delete any expense',
  'expenses.deleteOwn': 'Delete own expenses (same day)',
  'activity.view': 'See the activity log',
  // END permission labels
};

function permissionLabel(key) {
  return PERMISSION_LABELS[key] || key;
}

/** Milliseconds of a stored expiresAt (Firestore Timestamp, Date or null). */
function millis(t) {
  if (!t) return null;
  if (typeof t.toMillis === 'function') return t.toMillis();
  if (t instanceof Date) return t.getTime();
  return null;
}

/**
 * Extra permissions given (new or with a changed end) and taken back,
 * between two grants maps. Removing a grant that had already run out is
 * housekeeping, not a revoke, and isn't reported.
 */
function grantChanges(beforeGrants = {}, afterGrants = {}, now = Date.now()) {
  const b = beforeGrants || {};
  const a = afterGrants || {};
  const granted = [];
  const revoked = [];
  for (const key of Object.keys(a)) {
    const end = millis(a[key]?.expiresAt);
    if (!(key in b) || millis(b[key]?.expiresAt) !== end) {
      if (end === null || end > now) granted.push({ permission: key, expiresAt: end });
    }
  }
  for (const key of Object.keys(b)) {
    if (key in a) continue;
    const end = millis(b[key]?.expiresAt);
    if (end === null || end > now) revoked.push({ permission: key });
  }
  return { granted, revoked };
}

/** "for 5 hours", "for 3 days", or '' for no end. */
function durationPhrase(expiresAt, now = Date.now()) {
  if (expiresAt == null) return '';
  const hours = Math.max(1, Math.round((expiresAt - now) / 3600e3));
  if (hours < 48) return ` for ${hours} hour${hours === 1 ? '' : 's'}`;
  const days = Math.round(hours / 24);
  return ` for ${days} days`;
}

function roleLabel(role) {
  return ROLE_LABELS[role] || 'Member';
}

function statusOf(doc) {
  if (!doc) return null;
  return doc.status || 'active';
}

/**
 * @param {object|null} before participant data before the write (null on create)
 * @param {object|null} after participant data after the write (null on delete)
 * @param {number} now
 * @param {string|null} actorId who made the change (from the trigger's auth)
 * @returns {{
 *   notify: Array<{kind: string, to: 'member'|'inviter'|'owner'}>,
 *   inviteStatus: null|'pending'|'accepted'|'declined'|'cancelled',
 *   roster: null|'add'|'remove'
 * }}
 *   notify: notifications to create. 'member' is the participant, 'inviter'
 *     whoever sent the (latest) invite, 'owner' the business owner.
 *   inviteStatus: new state for the member's invite notification.
 *   roster: change to the business's participantIds.
 */
function teamEvents(before, after, now = Date.now(), actorId = null) {
  const was = statusOf(before);
  const status = statusOf(after);
  const out = { notify: [], inviteStatus: null, roster: null };

  // A new invite, or inviting again after a decline.
  if (status === 'invited' && was !== 'invited') {
    out.notify.push({ kind: 'team.invite', to: 'member' });
    out.notify.push({ kind: 'team.inviteSent', to: 'inviter' });
    out.inviteStatus = 'pending';
    return out;
  }

  if (was === 'invited' && status === 'active') {
    out.notify.push({ kind: 'team.inviteAccepted', to: 'inviter' });
    out.inviteStatus = 'accepted';
    out.roster = 'add';
    return out;
  }

  if (was === 'invited' && status === 'declined') {
    out.notify.push({ kind: 'team.inviteDeclined', to: 'inviter' });
    out.inviteStatus = 'declined';
    return out;
  }

  if (was === 'invited' && status === null) {
    out.inviteStatus = 'cancelled';
    return out;
  }

  if (was === 'active' && status === null) {
    // The member left on their own: tell the owner and managers instead.
    const left = actorId != null && actorId === before.userId;
    out.notify.push(left
      ? { kind: 'team.memberLeft', to: 'managers' }
      : { kind: 'team.removed', to: 'member' });
    out.roster = 'remove';
    return out;
  }

  // Members created active (before invites existed) still join the roster.
  if (was === null && status === 'active') {
    out.roster = 'add';
    return out;
  }

  if (was === 'active' && status === 'active') {
    if (before.role !== after.role) {
      out.notify.push({ kind: 'team.roleChanged', to: 'member' });
    }
    if ((before.isActive !== false) !== (after.isActive !== false)) {
      out.notify.push({
        kind: after.isActive === false ? 'team.suspended' : 'team.restored',
        to: 'member',
      });
    }
    const { granted, revoked } = grantChanges(before.grants, after.grants, now);
    for (const g of granted) {
      out.notify.push({ kind: 'team.permissionGranted', to: 'member', ...g });
    }
    for (const r of revoked) {
      out.notify.push({ kind: 'team.permissionRevoked', to: 'member', ...r });
    }
  }
  return out;
}

/**
 * Title and body for a notification. The server owns the wording (it is
 * also the push text); the app picks icon and actions by kind.
 * @param {string} kind
 * @param {{businessName: string, memberName: string, inviterName: string,
 *   role: string, permission?: string, expiresAt?: number|null, now?: number}} c
 */
function notificationText(kind, c) {
  const role = roleLabel(c.role);
  const biz = c.businessName || 'a business';
  switch (kind) {
    case 'team.invite':
      return {
        title: `Invitation to ${biz}`,
        body: `${c.inviterName || 'Someone'} invited you to join ${biz} as ${role}.`,
      };
    case 'team.inviteSent':
      return {
        title: 'Invite sent',
        body: `You invited ${c.memberName || 'a user'} to join ${biz} as ${role}.`,
      };
    case 'team.inviteAccepted':
      return {
        title: 'Invite accepted',
        body: `${c.memberName || 'A user'} joined ${biz} as ${role}.`,
      };
    case 'team.inviteDeclined':
      return {
        title: 'Invite declined',
        body: `${c.memberName || 'A user'} declined your invite to ${biz}.`,
      };
    case 'team.memberLeft':
      return {
        title: 'Member left',
        body: `${c.memberName || 'A member'} left ${biz}.`,
      };
    case 'team.removed':
      return { title: `Removed from ${biz}`, body: `You no longer have access to ${biz}.` };
    case 'team.roleChanged':
      return { title: 'Role changed', body: `You are now ${role} in ${biz}.` };
    case 'team.suspended':
      return { title: 'Access suspended', body: `Your access to ${biz} was suspended.` };
    case 'team.restored':
      return { title: 'Access restored', body: `Your access to ${biz} was restored.` };
    case 'team.permissionGranted':
      return {
        title: `New permission in ${biz}`,
        body: `You can now: ${permissionLabel(c.permission)}`
          + `${durationPhrase(c.expiresAt, c.now)}.`,
      };
    case 'team.permissionRevoked':
      return {
        title: `Permission removed in ${biz}`,
        body: `You can no longer: ${permissionLabel(c.permission)}.`,
      };
    default:
      return { title: 'Digital Munshi', body: '' };
  }
}

module.exports = {
  teamEvents, notificationText, roleLabel, grantChanges, durationPhrase, PERMISSION_LABELS,
};

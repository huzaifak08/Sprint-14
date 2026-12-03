/**
 * What a change to a participants/{businessId_userId} doc means for
 * notifications and the business roster. Pure: no Firestore access, so it
 * is unit-tested directly.
 *
 * A participant's status is 'invited' -> 'active' or 'declined'. Docs
 * written before invites existed have no status and count as active.
 */

const ROLE_LABELS = { owner: 'Owner', manager: 'Manager', admin: 'Manager', salesman: 'Salesman' };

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
 * @returns {{
 *   notify: Array<{kind: string, to: 'member'|'inviter'}>,
 *   inviteStatus: null|'pending'|'accepted'|'declined'|'cancelled',
 *   roster: null|'add'|'remove'
 * }}
 *   notify: notifications to create. 'member' is the participant, 'inviter'
 *     whoever sent the (latest) invite.
 *   inviteStatus: new state for the member's invite notification.
 *   roster: change to the business's participantIds.
 */
function teamEvents(before, after) {
  const was = statusOf(before);
  const now = statusOf(after);
  const out = { notify: [], inviteStatus: null, roster: null };

  // A new invite, or inviting again after a decline.
  if (now === 'invited' && was !== 'invited') {
    out.notify.push({ kind: 'team.invite', to: 'member' });
    out.notify.push({ kind: 'team.inviteSent', to: 'inviter' });
    out.inviteStatus = 'pending';
    return out;
  }

  if (was === 'invited' && now === 'active') {
    out.notify.push({ kind: 'team.inviteAccepted', to: 'inviter' });
    out.inviteStatus = 'accepted';
    out.roster = 'add';
    return out;
  }

  if (was === 'invited' && now === 'declined') {
    out.notify.push({ kind: 'team.inviteDeclined', to: 'inviter' });
    out.inviteStatus = 'declined';
    return out;
  }

  if (was === 'invited' && now === null) {
    out.inviteStatus = 'cancelled';
    return out;
  }

  if (was === 'active' && now === null) {
    out.notify.push({ kind: 'team.removed', to: 'member' });
    out.roster = 'remove';
    return out;
  }

  // Members created active (before invites existed) still join the roster.
  if (was === null && now === 'active') {
    out.roster = 'add';
    return out;
  }

  if (was === 'active' && now === 'active') {
    if (before.role !== after.role) {
      out.notify.push({ kind: 'team.roleChanged', to: 'member' });
    }
    if ((before.isActive !== false) !== (after.isActive !== false)) {
      out.notify.push({
        kind: after.isActive === false ? 'team.suspended' : 'team.restored',
        to: 'member',
      });
    }
  }
  return out;
}

/**
 * Title and body for a notification. The server owns the wording (it is
 * also the push text); the app picks icon and actions by kind.
 * @param {string} kind
 * @param {{businessName: string, memberName: string, inviterName: string, role: string}} c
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
    case 'team.removed':
      return { title: `Removed from ${biz}`, body: `You no longer have access to ${biz}.` };
    case 'team.roleChanged':
      return { title: 'Role changed', body: `You are now ${role} in ${biz}.` };
    case 'team.suspended':
      return { title: 'Access suspended', body: `Your access to ${biz} was suspended.` };
    case 'team.restored':
      return { title: 'Access restored', body: `Your access to ${biz} was restored.` };
    default:
      return { title: 'Digital Munshi', body: '' };
  }
}

module.exports = { teamEvents, notificationText, roleLabel };

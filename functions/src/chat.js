/**
 * Direct messages: chats/{uidA_uidB}/messages/{id}.
 *
 * Phones write messages; this keeps the chat's last-message preview and the
 * other person's unread count, sends the push, and removes chats between
 * people who no longer share a business.
 */
const { FieldValue } = require('firebase-admin/firestore');

/** "24 hours" / "7 days". */
function retentionLabel(days) {
  return days === 1 ? '24 hours' : `${days} days`;
}

/**
 * One-line text for a message, used in the chat list and in pushes.
 * [senderName] is only used for system lines ("Sara set ...").
 */
function previewOf(m, senderName = '') {
  if (!m) return '';
  if (m.deletedAt) return 'Message deleted';
  if (m.type === 'product') {
    const title = (m.product && m.product.title) || 'a product';
    return `Shared ${title}`;
  }
  if (m.type === 'system' && m.event === 'retention') {
    const who = senderName || 'Someone';
    return `${who} set messages to disappear after ${retentionLabel(m.days)}`;
  }
  if (m.type === 'system' && m.event === 'cleared') {
    return `${senderName || 'Someone'} cleared the chat`;
  }
  const text = (m.text || '').replace(/\s+/g, ' ').trim();
  return text.length > 140 ? `${text.slice(0, 139)}…` : text;
}

/** Milliseconds of a Firestore Timestamp, Date or number (else null). */
function millisOf(t) {
  if (!t) return null;
  if (typeof t.toMillis === 'function') return t.toMillis();
  if (t instanceof Date) return t.getTime();
  return typeof t === 'number' ? t : null;
}

/** The other person in a two-person chat. */
function otherMember(members, uid) {
  return (members || []).find((m) => m !== uid) || null;
}

/** Ids of businesses [uid] has joined or owns, except [exceptBid]. */
async function businessesOf(db, uid, exceptBid) {
  const [owned, links] = await Promise.all([
    db.collection('businesses').where('ownerId', '==', uid).get(),
    db.collection('participants').where('userId', '==', uid).get(),
  ]);
  const ids = new Set();
  for (const b of owned.docs) {
    if (!b.get('deletedAt')) ids.add(b.id);
  }
  for (const l of links.docs) {
    if ((l.get('status') ?? 'active') === 'active') ids.add(l.get('businessId'));
  }
  ids.delete(exceptBid);
  return ids;
}

/**
 * [uid] has left [businessId] (or was removed, or the business is going).
 * Each of their chats is deleted unless the two still share another
 * business, in which case it moves to that one.
 */
async function cleanUpChatsAfterLeaving(db, businessId, uid) {
  const chats = await db.collection('chats').where('members', 'array-contains', uid).get();
  if (chats.empty) return 0;
  const mine = await businessesOf(db, uid, businessId);
  let deleted = 0;
  for (const chat of chats.docs) {
    const other = otherMember(chat.get('members'), uid);
    const theirs = other ? await businessesOf(db, other, businessId) : new Set();
    const shared = [...mine].find((b) => theirs.has(b));
    if (!shared) {
      await db.recursiveDelete(chat.ref);
      deleted++;
    } else if (chat.get('businessId') === businessId) {
      await chat.ref.update({ businessId: shared });
    }
  }
  return deleted;
}

/** Deletes every chat [uid] is in (account deletion). */
async function deleteChatsOf(db, uid) {
  const chats = await db.collection('chats').where('members', 'array-contains', uid).get();
  for (const chat of chats.docs) await db.recursiveDelete(chat.ref);
}

/**
 * What a message write changes on its chat. Pure, for tests.
 * @returns {{preview: object|null, countFor: string|null, pushTo: string|null,
 *   resetUnread: boolean}}
 *   preview: new lastMessage, or null to leave it;
 *   countFor: whose unread count goes up; pushTo: who gets a push;
 *   resetUnread: the chat was cleared, so nothing is unread any more.
 */
function messageEffects(chat, messageId, before, after, senderName = '') {
  const none = { preview: null, countFor: null, pushTo: null, resetUnread: false };
  if (!after || !chat) return none; // expired (TTL) or chat gone

  const preview = {
    id: messageId,
    type: after.type,
    text: previewOf(after, senderName),
    senderId: after.senderId,
    deleted: !!after.deletedAt,
  };

  if (!before) {
    // A retried trigger finds its own preview already there: count once.
    const already = chat.lastMessage && chat.lastMessage.id === messageId;
    const to = otherMember(chat.members, after.senderId);
    // The reader had the chat open and already marked it read past this
    // message (this trigger runs a moment after the message lands).
    const readAt = millisOf(chat.readAt && chat.readAt[to]);
    const sentAt = millisOf(after.createdAt);
    const alreadyRead = readAt != null && sentAt != null && readAt >= sentAt;
    const counts = after.type !== 'system' && !already && !alreadyRead && to;
    const muted = (chat.mutedBy || []).includes(to);
    return {
      preview,
      countFor: counts ? to : null,
      pushTo: counts && !muted ? to : null,
      resetUnread: after.type === 'system' && after.event === 'cleared',
    };
  }

  // Edited, deleted or hidden: only the preview of the latest message moves.
  const isLatest = chat.lastMessage && chat.lastMessage.id === messageId;
  const textChanged = before.text !== after.text || !!before.deletedAt !== !!after.deletedAt;
  return { ...none, preview: isLatest && textChanged ? preview : null };
}

/** Applies [messageEffects] for one message write. */
async function onMessageWritten(db, { chatId, messageId, before, after, push }) {
  const chatRef = db.collection('chats').doc(chatId);
  const chatSnap = await chatRef.get();
  if (!chatSnap.exists) return null;
  const chat = chatSnap.data();

  const sender = after ? await db.collection('users').doc(after.senderId).get() : null;
  const senderName = (sender && (sender.get('name') || sender.get('email'))) || '';
  const fx = messageEffects(chat, messageId, before, after, senderName);

  const update = {};
  if (fx.preview) {
    update.lastMessage = fx.preview;
    if (!before) update.lastMessageAt = after.createdAt || FieldValue.serverTimestamp();
  }
  if (fx.countFor) update[`unread.${fx.countFor}`] = FieldValue.increment(1);
  if (fx.resetUnread) update.unread = {};
  if (Object.keys(update).length) await chatRef.update(update);

  if (fx.pushTo && push) {
    await push(fx.pushTo, {
      id: `chat_${chatId}_${messageId}`,
      kind: 'chat.message',
      title: senderName || 'New message',
      body: fx.preview.text,
      data: { chatId, messageId, senderId: after.senderId },
      tag: `chat_${chatId}`,
    });
  }
  return fx;
}

module.exports = {
  previewOf,
  retentionLabel,
  otherMember,
  messageEffects,
  onMessageWritten,
  cleanUpChatsAfterLeaving,
  deleteChatsOf,
};

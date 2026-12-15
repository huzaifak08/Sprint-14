/**
 * Direct messages: chats/{uidA_uidB}/messages/{id}.
 *
 * Phones write messages; this keeps the chat's last-message preview and the
 * other person's unread count, sends the push, clears chats on request, and
 * removes chats between people who no longer share a business.
 */
const { randomUUID } = require('node:crypto');
const { FieldValue, Timestamp } = require('firebase-admin/firestore');
const { getStorage } = require('firebase-admin/storage');
const { logger } = require('firebase-functions/v2');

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
  if (m.type === 'voice') {
    const secs = Math.max(1, Math.round(((m.voice && m.voice.durationMs) || 0) / 1000));
    return `Voice message (${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, '0')})`;
  }
  if (m.type === 'file') {
    return (m.file && m.file.name) || 'Document';
  }
  if (m.type === 'image' || m.type === 'video') {
    const caption = (m.text || '').replace(/\s+/g, ' ').trim();
    if (!caption) return m.type === 'video' ? 'Video' : 'Photo';
    return caption.length > 140 ? `${caption.slice(0, 139)}…` : caption;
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

/** How long messages can be kept, in days (the app's choices). */
const RETENTION_DAYS = [1, 7, 30];

/**
 * How many days message [m] was sent to last: its expireAt minus its sentAt.
 * Both come from the sender's clock, so a phone set wrong doesn't matter.
 * Snapped to the nearest of [RETENTION_DAYS]; 30 when unknown.
 */
function retentionOf(m) {
  const sent = millisOf(m && m.sentAt);
  const expires = millisOf(m && m.expireAt);
  if (sent == null || expires == null) return 30;
  const days = (expires - sent) / 86400e3;
  return RETENTION_DAYS.reduce(
    (best, d) => (Math.abs(d - days) < Math.abs(best - days) ? d : best),
  );
}

/**
 * When new message [m] should disappear by the server's clock: its
 * createdAt plus [retentionOf] days. Null when that's already its expireAt
 * (within a second), or there's no server time to go by. Pure, for tests.
 */
function correctedExpiry(m) {
  const at = millisOf(m && m.createdAt);
  if (at == null) return null;
  const target = at + retentionOf(m) * 86400e3;
  const current = millisOf(m.expireAt);
  if (current != null && Math.abs(current - target) < 1000) return null;
  return Timestamp.fromMillis(target);
}

/** The file a message carries (photo, voice note, video or document). */
function filePathOf(m) {
  if (!m) return undefined;
  return (m.image && m.image.path) || (m.voice && m.voice.path)
    || (m.video && m.video.path) || (m.file && m.file.path) || undefined;
}

/**
 * The file (photo or voice note) to delete after a message write: the
 * message, or its file, is gone. Only files in this chat's folder. Pure,
 * for tests.
 */
function fileToDelete(chatId, before, after) {
  const had = filePathOf(before);
  if (typeof had !== 'string' || !had.startsWith(`chats/${chatId}/`)) return null;
  return had === filePathOf(after) ? null : had;
}

/** Deletes every file in [chatId]'s photo folder (missing ones are fine). */
async function deleteChatFiles(chatId, bucket = getStorage().bucket()) {
  try {
    await bucket.deleteFiles({ prefix: `chats/${chatId}/`, force: true });
  } catch (e) {
    logger.warn('Chat files not deleted', { chatId, error: String(e) });
  }
}

/**
 * Deletes chat photos older than any message can live (30 days, plus a day
 * for the TTL delete to run, plus one spare). Catches files whose message
 * was never written: an upload the sender gave up on, or an app closed
 * between the upload and the message. Returns how many were deleted.
 */
async function deleteOldChatFiles(bucket = getStorage().bucket(), now = Date.now()) {
  const cutoff = now - 32 * 86400e3;
  let deleted = 0;
  let query = { prefix: 'chats/', maxResults: 1000, autoPaginate: false };
  while (query) {
    const [files, next] = await bucket.getFiles(query);
    for (const file of files) {
      const created = Date.parse(file.metadata && file.metadata.timeCreated);
      if (Number.isFinite(created) && created < cutoff) {
        await file.delete({ ignoreNotFound: true });
        deleted++;
      }
    }
    query = next || null;
  }
  return deleted;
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
      await deleteChatFiles(chat.id);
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
  for (const chat of chats.docs) {
    await db.recursiveDelete(chat.ref);
    await deleteChatFiles(chat.id);
  }
}

/** How many recently counted message ids a chat remembers (retry guard). */
const RECENT_COUNTED = 20;

/**
 * The chat list's summary of message [m]. [at] and [expireAt] let the app
 * hide it once the message has disappeared; [event] and [days] let it word
 * system notes itself ("You cleared the chat").
 */
function previewDoc(messageId, m, senderName = '') {
  const p = {
    id: messageId,
    type: m.type,
    text: previewOf(m, senderName),
    senderId: m.senderId,
    deleted: !!m.deletedAt,
  };
  if (m.event) p.event = m.event;
  if (m.days != null) p.days = m.days;
  if (m.createdAt) p.at = m.createdAt;
  if (m.expireAt) p.expireAt = m.expireAt;
  return p;
}

/**
 * What a message write changes on its chat. Pure, for tests.
 * @returns {{preview: object|null, countFor: string|null, pushTo: string|null,
 *   resetUnread: boolean, counted: string[]|null, clearPreviewFor: boolean,
 *   previewFor: Object<string, object>, refindFor: string[]}}
 *   preview: new lastMessage, or null to leave it;
 *   countFor: whose unread count goes up; pushTo: who gets a push;
 *   resetUnread: the chat was cleared, so nothing is unread any more;
 *   counted: the chat's new list of recently counted message ids;
 *   clearPreviewFor: a newer message replaces everyone's own preview;
 *   previewFor: per-person previews to rewrite (an edit of one of them);
 *   refindFor: people who hid their preview's message and need another.
 */
function messageEffects(chat, messageId, before, after, senderName = '') {
  const none = {
    preview: null, countFor: null, pushTo: null, resetUnread: false,
    counted: null, clearPreviewFor: false, previewFor: {}, refindFor: [],
  };
  if (!after || !chat) return none; // expired (TTL), cleared or chat gone

  const preview = previewDoc(messageId, after, senderName);

  if (!before) {
    // A retried trigger finds this message already counted: count once.
    const counted = chat.counted || [];
    const already = counted.includes(messageId)
      || (chat.lastMessage && chat.lastMessage.id === messageId);
    const to = otherMember(chat.members, after.senderId);
    // The reader had the chat open and already marked it read past this
    // message (this trigger runs a moment after the message lands).
    const readAt = millisOf(chat.readAt && chat.readAt[to]);
    const sentAt = millisOf(after.createdAt);
    const alreadyRead = readAt != null && sentAt != null && readAt >= sentAt;
    const counts = after.type !== 'system' && !already && !alreadyRead && !!to;
    const muted = (chat.mutedBy || []).includes(to);
    // Triggers don't run in order: an older message must not replace the
    // preview of a newer one.
    const lastAt = millisOf(chat.lastMessageAt);
    const newest = lastAt == null || sentAt == null || sentAt >= lastAt;
    return {
      ...none,
      preview: newest ? preview : null,
      clearPreviewFor: newest,
      countFor: counts ? to : null,
      pushTo: counts && !muted ? to : null,
      counted: counts ? [...counted, messageId].slice(-RECENT_COUNTED) : null,
      resetUnread: after.type === 'system' && after.event === 'cleared',
    };
  }

  // Edited, deleted or hidden: only previews showing this message move.
  const isLatest = !!(chat.lastMessage && chat.lastMessage.id === messageId);
  const textChanged = before.text !== after.text || !!before.deletedAt !== !!after.deletedAt;
  const own = chat.previewFor || {};
  const shows = (uid) => !!(own[uid] && own[uid].id === messageId);

  const previewFor = {};
  if (textChanged) {
    for (const uid of Object.keys(own)) if (shows(uid)) previewFor[uid] = preview;
  }
  const hiddenBefore = before.hiddenFor || [];
  const refindFor = (after.hiddenFor || [])
    .filter((uid) => !hiddenBefore.includes(uid))
    .filter((uid) => (isLatest && !(uid in own)) || shows(uid));
  return {
    ...none,
    preview: isLatest && textChanged ? preview : null,
    previewFor,
    refindFor,
  };
}

/**
 * Applies [messageEffects] for one message write, and deletes the photo or
 * voice note of a message that's gone (disappeared, cleared, deleted for
 * everyone). A new message's expiry is reset by the server's clock (the
 * phone's may be wrong), and its preview carries the corrected time.
 */
async function onMessageWritten(db, { chatId, messageId, before, after, push, deleteFile }) {
  const gone = fileToDelete(chatId, before, after);
  if (gone && deleteFile) await deleteFile(gone);
  if (!after) return null; // deleted: nothing on the chat moves
  const expireAt = before ? null : correctedExpiry(after);
  if (expireAt) after = { ...after, expireAt };
  const chatRef = db.collection('chats').doc(chatId);
  const messageRef = chatRef.collection('messages').doc(messageId);
  const sender = await db.collection('users').doc(after.senderId).get();
  const senderName = (sender.exists && (sender.get('name') || sender.get('email'))) || '';

  // In a transaction, so two messages landing together can't overwrite
  // each other's preview or counts.
  const fx = await db.runTransaction(async (tx) => {
    const chatSnap = await tx.get(chatRef);
    // Read before any write; the message may be gone already (cleared).
    const messageSnap = expireAt ? await tx.get(messageRef) : null;
    if (!chatSnap.exists) return null;
    const chat = chatSnap.data();
    const effects = messageEffects(chat, messageId, before, after, senderName);

    const update = {};
    if (effects.preview) {
      update.lastMessage = effects.preview;
      if (!before) update.lastMessageAt = after.createdAt || FieldValue.serverTimestamp();
    }
    if (effects.clearPreviewFor && chat.previewFor) update.previewFor = FieldValue.delete();
    for (const [uid, p] of Object.entries(effects.previewFor)) {
      update[`previewFor.${uid}`] = p;
    }
    if (effects.refindFor.length) {
      // The latest message each of them can still see ({} for none).
      const recent = await tx.get(
        chatRef.collection('messages').orderBy('createdAt', 'desc').limit(30),
      );
      for (const uid of effects.refindFor) {
        const m = recent.docs.find((d) => !(d.get('hiddenFor') || []).includes(uid));
        update[`previewFor.${uid}`] = m ? previewDoc(m.id, m.data()) : {};
      }
    }
    if (effects.countFor) update[`unread.${effects.countFor}`] = FieldValue.increment(1);
    if (effects.counted) update.counted = effects.counted;
    if (effects.resetUnread) update.unread = {};
    if (Object.keys(update).length) tx.update(chatRef, update);
    // Rewriting the message runs this trigger again, as an update that
    // changes nothing on the chat.
    if (messageSnap && messageSnap.exists) tx.update(messageRef, { expireAt });
    return effects;
  });

  if (fx && fx.pushTo && push) {
    await push(fx.pushTo, {
      id: `chat_${chatId}_${messageId}`,
      kind: 'chat.message',
      title: senderName || 'New message',
      body: `${{ image: '📷 ', voice: '🎤 ', video: '🎥 ', file: '📄 ' }[after.type] || ''}${fx.preview ? fx.preview.text : previewOf(after, senderName)}`,
      data: { chatId, messageId, senderId: after.senderId },
      tag: `chat_${chatId}`,
    });
  }
  return fx;
}

/**
 * Deletes every message and photo of [chatId] for both people and leaves a
 * "cleared the chat" note by [uid]. Run on the server: people can't delete messages
 * themselves. Safe to run again if it stops part way. False when [uid]
 * isn't in the chat.
 */
async function clearChat(db, chatId, uid, bucket) {
  const chatRef = db.collection('chats').doc(chatId);
  const snap = await chatRef.get();
  if (!snap.exists || !(snap.get('members') || []).includes(uid)) return false;
  await db.recursiveDelete(chatRef.collection('messages'));
  // Each deleted photo message removes its own file too; this also takes
  // any upload that never became a message.
  await deleteChatFiles(chatId, bucket);
  const id = randomUUID();
  const days = snap.get('retentionDays') || 30;
  await chatRef.collection('messages').doc(id).set({
    id,
    senderId: uid,
    type: 'system',
    event: 'cleared',
    text: '',
    createdAt: FieldValue.serverTimestamp(),
    sentAt: FieldValue.serverTimestamp(),
    expireAt: Timestamp.fromMillis(Date.now() + days * 86400e3),
  });
  return true;
}

module.exports = {
  previewOf,
  retentionLabel,
  otherMember,
  fileToDelete,
  deleteChatFiles,
  deleteOldChatFiles,
  previewDoc,
  retentionOf,
  correctedExpiry,
  messageEffects,
  onMessageWritten,
  clearChat,
  cleanUpChatsAfterLeaving,
  deleteChatsOf,
};

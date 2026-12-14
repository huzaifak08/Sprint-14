// Cloud Storage rules tests. Run from functions/: npm run test:storage-rules
// (starts the Firestore and Storage emulators for a demo project; needs
// Java). The logo rules read Firestore, so both emulators run together.
const test = require('node:test');
const { after, before, beforeEach } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { doc, setDoc, Timestamp } = require('firebase/firestore');
const { ref, uploadBytes, getBytes, deleteObject } = require('firebase/storage');

const BID = 'shop';
let env;

const rules = (file) => fs.readFileSync(path.join(__dirname, '..', '..', file), 'utf8');

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-munshi',
    firestore: { rules: rules('firestore.rules') },
    storage: { rules: rules('storage.rules') },
  });
});

after(async () => env && env.cleanup());

const inAnHour = () => Timestamp.fromMillis(Date.now() + 3600e3);
const anHourAgo = () => Timestamp.fromMillis(Date.now() - 3600e3);

beforeEach(async () => {
  await env.clearFirestore();
  await env.clearStorage();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const member = (uid, role, extra = {}) =>
      setDoc(doc(db, 'participants', `${BID}_${uid}`), {
        businessId: BID, userId: uid, role, isActive: true, ...extra,
      });
    await setDoc(doc(db, 'businesses', BID), { ownerId: 'owner', name: 'Shop' });
    await member('manager', 'manager');
    await member('admin', 'admin'); // old name for manager
    await member('sam', 'salesman');
    await member('gone', 'manager', { isActive: false });
    await member('pend', 'manager', { status: 'invited' });
    await member('helper', 'salesman', {
      grants: { 'business.edit': { grantedBy: 'owner', grantedAt: anHourAgo(), expiresAt: inAnHour() } },
    });
    await member('lapsed', 'salesman', {
      grants: { 'business.edit': { grantedBy: 'owner', grantedAt: anHourAgo(), expiresAt: anHourAgo() } },
    });
    await member('forever', 'salesman', {
      grants: { 'business.edit': { grantedBy: 'owner', grantedAt: anHourAgo(), expiresAt: null } },
    });
    await uploadBytes(ref(ctx.storage(), `businesses/${BID}/logo.jpg`), new Uint8Array([1]), {
      contentType: 'image/jpeg',
    });
    await setDoc(doc(db, 'chats', 'owner_sam'), { members: ['owner', 'sam'], businessId: BID });
    await uploadBytes(ref(ctx.storage(), 'chats/owner_sam/old'), new Uint8Array([1]), {
      contentType: 'image/jpeg',
    });
  });
});

const storageAs = (uid) => env.authenticatedContext(uid, { email_verified: true }).storage();
const storageAsUnverified = (uid) => env.authenticatedContext(uid, { email_verified: false }).storage();
const image = new Uint8Array([1, 2, 3]);
const uploadLogo = (uid, bid = BID, contentType = 'image/jpeg', bytes = image) =>
  uploadBytes(ref(storageAs(uid), `businesses/${bid}/logo.jpg`), bytes, { contentType });

test('owner and managers can change the logo; salesmen cannot', async () => {
  await assertSucceeds(uploadLogo('owner'));
  await assertSucceeds(uploadLogo('manager'));
  await assertSucceeds(uploadLogo('admin'));
  await assertFails(uploadLogo('sam'));
  await assertFails(uploadLogo('stranger'));
});

test('suspended members and pending invitees cannot change the logo', async () => {
  await assertFails(uploadLogo('gone'));
  await assertFails(uploadLogo('pend'));
});

test('an unexpired business.edit extra permission allows it; an expired one not', async () => {
  await assertSucceeds(uploadLogo('helper'));
  await assertSucceeds(uploadLogo('forever'));
  await assertFails(uploadLogo('lapsed'));
});

test('deleting the logo follows the same rule', async () => {
  await assertFails(deleteObject(ref(storageAs('sam'), `businesses/${BID}/logo.jpg`)));
  await assertSucceeds(deleteObject(ref(storageAs('manager'), `businesses/${BID}/logo.jpg`)));
});

test('a business not in Firestore yet accepts its first logo', async () => {
  // The app uploads the logo before the new business document.
  await assertSucceeds(uploadLogo('owner', 'brand-new'));
});

test('only images under 5 MB', async () => {
  await assertFails(uploadLogo('owner', BID, 'text/plain'));
  await assertFails(uploadLogo('owner', BID, 'image/jpeg', new Uint8Array(5 * 1024 * 1024)));
});

test('chat videos may be up to 50 MB; photos and voice notes 5 MB', async () => {
  const put = (id, size, contentType) => uploadBytes(
    ref(storageAs('sam'), `chats/owner_sam/${id}`), new Uint8Array(size), { contentType });
  await assertSucceeds(put('big-video', 6 * 1024 * 1024, 'video/mp4'));
  await assertFails(put('huge-video', 50 * 1024 * 1024, 'video/mp4'));
  await assertFails(put('big-photo', 6 * 1024 * 1024, 'image/jpeg'));
  await assertFails(put('big-voice', 6 * 1024 * 1024, 'audio/mp4'));
  await assertSucceeds(put('big-doc', 20 * 1024 * 1024, 'application/octet-stream'));
  await assertFails(put('huge-doc', 26 * 1024 * 1024, 'application/octet-stream'));
});

test('any verified user can read logos; unverified and signed-out users cannot', async () => {
  await assertSucceeds(getBytes(ref(storageAs('stranger'), `businesses/${BID}/logo.jpg`)));
  await assertFails(getBytes(ref(storageAsUnverified('stranger'), `businesses/${BID}/logo.jpg`)));
  await assertFails(
    getBytes(ref(env.unauthenticatedContext().storage(), `businesses/${BID}/logo.jpg`)),
  );
});

test('chat photos: the two people upload once and read; nobody deletes', async () => {
  const photo = (uid, id, contentType = 'image/jpeg', chat = 'owner_sam') =>
    uploadBytes(ref(storageAs(uid), `chats/${chat}/${id}`), image, { contentType });
  await assertSucceeds(photo('sam', 'p1'));
  await assertSucceeds(photo('owner', 'p2'));
  await assertFails(photo('manager', 'p3')); // not in the chat
  await assertFails(photo('sam', 'p4', 'image/png')); // always re-encoded to JPEG
  await assertSucceeds(photo('sam', 'v1', 'audio/mp4')); // a voice note
  await assertFails(photo('sam', 'v2', 'audio/wav'));
  await assertSucceeds(photo('sam', 'm1', 'video/mp4')); // a video
  await assertFails(photo('sam', 'm2', 'video/quicktime')); // always re-encoded to MP4
  await assertSucceeds(photo('sam', 'd1', 'application/octet-stream')); // a document
  await assertFails(photo('sam', 'd2', 'text/html')); // never served as a page
  await assertFails(photo('sam', 'p5', 'image/jpeg', 'nochat'));
  await assertFails(photo('sam', 'old')); // can't replace a photo
  await assertSucceeds(getBytes(ref(storageAs('owner'), 'chats/owner_sam/old')));
  await assertFails(getBytes(ref(storageAs('manager'), 'chats/owner_sam/old')));
  await assertFails(getBytes(ref(storageAsUnverified('sam'), 'chats/owner_sam/old')));
  await assertFails(deleteObject(ref(storageAs('sam'), 'chats/owner_sam/old')));
});

import { createHash } from 'node:crypto';
import type { Firestore } from 'firebase-admin/firestore';
import { Timestamp } from 'firebase-admin/firestore';
import type { Adapter, AdapterPayload } from 'oidc-provider';

export const AUTH_COLLECTION = 'mcpAuth';

/**
 * Sign-ins and tokens in Firestore, where the security rules give the app no
 * access. A token is only stored as its hash, so reading the database doesn't
 * give a usable one.
 */
export const firestoreAdapter = (db: Firestore) => (name: string): Adapter => {
  const collection = db.collection(AUTH_COLLECTION);
  const ref = (id: string) => collection.doc(`${name}_${createHash('sha256').update(id).digest('base64url')}`);

  const read = (data: FirebaseFirestore.DocumentData | undefined, id?: string): AdapterPayload | undefined => {
    if (!data || (data.expiresAt && data.expiresAt.toMillis() <= Date.now())) return undefined;
    return { ...JSON.parse(data.payload), ...(id && { jti: id }), ...(data.consumed && { consumed: data.consumed }) };
  };

  return {
    async upsert(id, payload, expiresIn) {
      const { jti: _, consumed, ...rest } = payload;
      await ref(id).set({
        payload: JSON.stringify(rest),
        grantId: payload.grantId ?? null,
        consumed: consumed ?? null,
        expiresAt: expiresIn ? Timestamp.fromMillis(Date.now() + expiresIn * 1000) : null,
      });
    },
    async find(id) {
      if (name === 'Client') return undefined; // the only client is in the settings
      return read((await ref(id).get()).data(), id);
    },
    // Only for features that are off.
    async findByUid() {
      return undefined;
    },
    async findByUserCode() {
      return undefined;
    },
    async consume(id) {
      await ref(id).update({ consumed: Math.floor(Date.now() / 1000) });
    },
    async destroy(id) {
      await ref(id).delete();
    },
    async revokeByGrantId(grantId) {
      const batch = db.batch();
      for (const doc of (await collection.where('grantId', '==', grantId).get()).docs) batch.delete(doc.ref);
      await batch.commit();
    },
  };
};

import { deleteApp, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { readConfig } from '../src/config.ts';

/** Never the live project: stops unless both emulators are in use. */
const { FIRESTORE_EMULATOR_HOST, FIREBASE_AUTH_EMULATOR_HOST } = process.env;
if (!FIRESTORE_EMULATOR_HOST || !FIREBASE_AUTH_EMULATOR_HOST) {
  throw new Error('Run this with the emulators: npm run test:emulator, or npm run demo');
}

const PROJECT = 'demo-munshi';
export const PASSWORD = 'demo-password';
export const app = initializeApp({ projectId: PROJECT });
export const db = getFirestore(app);
export const auth = getAuth(app);
export const stop = () => deleteApp(app);

export const config = (port: number, extra: Record<string, string> = {}) => readConfig({
  PUBLIC_URL: `http://localhost:${port}`,
  PORT: String(port),
  OWNER_UID: 'owner',
  OWNER_EMAIL: 'owner@example.com',
  GOOGLE_CLOUD_PROJECT: PROJECT,
  FIREBASE_API_KEY: 'demo-key',
  COOKIE_KEY: 'only-for-the-emulator-0123456789abcdef',
  ...extra,
});

export async function addUser(uid: string, emailVerified = true) {
  await auth.deleteUser(uid).catch(() => {});
  await auth.createUser({ uid, email: `${uid}@example.com`, password: PASSWORD, emailVerified });
}

/** Signs in as the browser would, for an ID token. */
export async function idTokenOf(uid: string): Promise<string> {
  const answer = await fetch(
    `http://${FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: `${uid}@example.com`, password: PASSWORD, returnSecureToken: true }),
    },
  );
  return ((await answer.json()) as { idToken: string }).idToken;
}

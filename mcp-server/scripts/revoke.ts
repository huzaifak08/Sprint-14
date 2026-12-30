/**
 * Ends every connection of Claude at once: deletes all sign-ins and tokens.
 * Projects and the change log stay. Run: npm run revoke -- <firebase project>
 */
import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { AUTH_COLLECTION } from '../src/oauth/adapter.ts';

const projectId = process.argv[2];
if (!projectId) {
  console.error('Usage: npm run revoke -- <firebase project>');
  process.exit(1);
}
initializeApp({ projectId });
const db = getFirestore();
await db.recursiveDelete(db.collection(AUTH_COLLECTION));
console.log('Every connection is ended. Claude has to sign in again.');

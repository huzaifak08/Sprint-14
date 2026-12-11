/* One-time backfill: create the invite lookup userEmails/{email} -> { uid }
 * for every existing account. New and changed accounts are kept in step by
 * the onUserWritten function; this covers accounts made before it existed.
 *
 * Uses each account's Firebase Auth email (not the editable profile field).
 * Safe to run more than once.
 *
 *   GOOGLE_CLOUD_PROJECT=sprint14-d3ab2 npm run migrate:user-emails            # dry run
 *   GOOGLE_CLOUD_PROJECT=sprint14-d3ab2 npm run migrate:user-emails -- --write
 */
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');
const { emailKey, syncUserEmail } = require('../src/accounts');

const WRITE = process.argv.includes('--write');

initializeApp();
const db = getFirestore();

async function main() {
  let total = 0;
  let indexed = 0;
  let pageToken;
  do {
    const page = await getAuth().listUsers(1000, pageToken);
    for (const user of page.users) {
      total += 1;
      const key = emailKey(user.email);
      if (!key) {
        console.log(`skip ${user.uid} (no usable email)`);
        continue;
      }
      indexed += 1;
      if (WRITE) await syncUserEmail(db, user.uid);
    }
    pageToken = page.pageToken;
  } while (pageToken);

  console.log(
    `${total} account(s), ${indexed} with an email.` +
      (WRITE ? ' Lookup entries written.' : ' Dry run: re-run with --write to apply.'),
  );
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});

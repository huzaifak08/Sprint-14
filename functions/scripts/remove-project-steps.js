/* One-time cleanup: project steps are no longer tracked, so remove the
 * leftover `currentStep` field from every project document.
 *
 *   users/{uid}/projects/{id}.currentStep  -> deleted
 *
 * Nothing else on the document changes (updatedAt is left alone, so the
 * app's newest-edit-wins sync is unaffected). The app ignores the field, so
 * this only tidies the stored data.
 *
 * Safe to run more than once (documents without the field are skipped).
 *
 * Run with credentials for the project, e.g.:
 *   gcloud auth application-default login
 *   GOOGLE_CLOUD_PROJECT=sprint14-d3ab2 npm run migrate:project-steps            # dry run
 *   GOOGLE_CLOUD_PROJECT=sprint14-d3ab2 npm run migrate:project-steps -- --write
 */
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');

const WRITE = process.argv.includes('--write');

initializeApp();
const db = getFirestore();

async function main() {
  const snap = await db.collectionGroup('projects').get();

  let batch = db.batch();
  let pending = 0;
  let found = 0;

  for (const doc of snap.docs) {
    // Only users/{uid}/projects, never a same-named collection elsewhere.
    if (doc.ref.parent.parent?.parent?.id !== 'users') continue;
    if (doc.get('currentStep') === undefined) continue;

    found += 1;
    console.log(`${WRITE ? 'clearing' : 'would clear'} ${doc.ref.path}`);
    batch.update(doc.ref, { currentStep: FieldValue.delete() });
    pending += 1;

    if (pending >= 400) {
      if (WRITE) await batch.commit();
      batch = db.batch();
      pending = 0;
    }
  }
  if (pending > 0 && WRITE) await batch.commit();

  console.log(
    `${snap.size} project document(s) scanned, ${found} with currentStep.` +
      (WRITE ? ' Field removed.' : ' Dry run: re-run with --write to apply.'),
  );
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});

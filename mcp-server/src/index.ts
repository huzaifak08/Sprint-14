import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { createApp } from './app.ts';
import { readConfig } from './config.ts';

const config = readConfig();
initializeApp({ projectId: config.firebaseProject });
createApp({ config, db: getFirestore(), auth: getAuth() }).listen(config.port, () => {
  console.log(JSON.stringify({ severity: 'INFO', message: `Listening on port ${config.port}` }));
});

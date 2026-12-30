/** A local server with example data for MCP Inspector: npm run demo */
import { createApp } from '../src/app.ts';
import { dayOf, startOf } from '../src/days.ts';
import { addUser, auth, config, db, PASSWORD } from './emulator.ts';
import { connect } from './sign_in.ts';

const settings = config(8787, {
  EXTRA_REDIRECT_URIS: 'http://localhost:6274/oauth/callback,http://127.0.0.1:6274/oauth/callback,http://127.0.0.1:6276/oauth/callback',
});
await addUser('owner');
const projects = db.collection('users/owner/projects');
for (const [id, appName] of [['demo-1', 'Tippora'], ['demo-2', 'Raza Meet']] as const) {
  await projects.doc(id).set({
    id, appName, packageName: `com.example.${id.replace('-', '')}`, createdAt: startOf(dayOf(new Date())),
    password: 'never shown', updatedAt: new Date(),
  });
}
createApp({ config: settings, db, auth }).listen(settings.port, async () => {
  const { access_token: token } = await connect(settings.publicUrl);
  console.log(`
Ready: ${settings.mcpUrl}

In another terminal (the demo token lasts an hour):
npx @modelcontextprotocol/inspector --transport http --server-url ${settings.mcpUrl} --header "Authorization: Bearer ${token}"

The sign-in page takes owner@example.com and ${PASSWORD}. Stop with Ctrl+C.
`);
});

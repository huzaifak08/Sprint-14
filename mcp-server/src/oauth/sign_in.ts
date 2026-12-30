import { randomBytes } from 'node:crypto';
import { type Response, Router } from 'express';
import type Provider from 'oidc-provider';
import { CLIENT_ID, type Config, SCOPE } from '../config.ts';
import type { Owner } from '../owner.ts';

/**
 * The page where the owner signs in with the Digital Munshi account and
 * approves Claude, in one step. Firebase checks the password or Google
 * account in the browser; this server only gets the resulting ID token.
 */
export function signInRoutes(provider: Provider, owner: Owner, config: Config): Router {
  const router = Router();

  router.get('/interaction/:uid', async (req, res) => {
    const { params } = await provider.interactionDetails(req, res);
    sendPage(res, config, new URL(String(params.redirect_uri)).host);
  });

  router.post('/interaction/:uid', async (req, res) => {
    const { params, grantId } = await provider.interactionDetails(req, res);
    const finish = async (result: Parameters<Provider['interactionResult']>[2]) => {
      const redirectTo = await provider.interactionResult(req, res, result, { mergeWithLastSubmission: false });
      res.json({ redirectTo });
    };
    if (req.body?.cancel === true) {
      await finish({ error: 'access_denied', error_description: 'Cancelled' });
      return;
    }
    const uid = typeof req.body?.idToken === 'string' ? await owner.signIn(req.body.idToken) : null;
    if (!uid) {
      res.status(403).json({ error: 'This account may not use this connector.' });
      return;
    }
    const existing = grantId ? await provider.Grant.find(grantId) : undefined;
    const grant = existing?.accountId === uid ? existing : new provider.Grant({ accountId: uid, clientId: CLIENT_ID });
    if (String(params.scope ?? '').split(' ').includes('offline_access')) grant.addOIDCScope('offline_access');
    grant.addResourceScope(config.mcpUrl, SCOPE);
    await finish({ login: { accountId: uid, remember: false }, consent: { grantId: await grant.save() } });
  });

  return router;
}

const escape = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

const FIREBASE_JS = 'https://www.gstatic.com/firebasejs/13.5.1';

function sendPage(res: Response, config: Config, returnsTo: string) {
  const nonce = randomBytes(16).toString('base64');
  const emulator = process.env.FIREBASE_AUTH_EMULATOR_HOST;
  const authDomain = `${config.firebaseProject}.firebaseapp.com`;
  const settings = JSON.stringify({ apiKey: config.firebaseApiKey, authDomain, projectId: config.firebaseProject })
    .replace(/</g, '\\u003c');
  res.set({
    'Cache-Control': 'no-store',
    'Referrer-Policy': 'strict-origin',
    'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': [
      "default-src 'none'",
      `script-src 'nonce-${nonce}' https://www.gstatic.com https://apis.google.com`,
      `style-src 'nonce-${nonce}'`,
      `connect-src 'self' https://identitytoolkit.googleapis.com https://securetoken.googleapis.com${emulator ? ` http://${emulator}` : ''}`,
      `frame-src https://${authDomain}${emulator ? ` http://${emulator}` : ''}`,
      "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
    ].join('; '),
  });
  res.type('html').send(`<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Connect Claude to Digital Munshi</title>
<style nonce="${nonce}">
  body { font: 16px/1.5 system-ui, sans-serif; margin: 0; background: #f4f5f7; color: #1d2433; }
  main { max-width: 380px; margin: 8vh auto; padding: 28px; background: #fff; border-radius: 18px; box-sizing: border-box; }
  h1 { font-size: 20px; margin: 0 0 8px; } p { margin: 0 0 14px; } small { color: #667; }
  input, button { width: 100%; box-sizing: border-box; font: inherit; padding: 12px; margin: 0 0 10px; border-radius: 12px; border: 1px solid #c9ced8; }
  button { background: #1f4fd8; color: #fff; border: 0; font-weight: 700; cursor: pointer; }
  button.plain { background: #eef0f4; color: #1d2433; } button:disabled { opacity: .5; }
  #message { color: #b3261e; min-height: 1.5em; }
</style></head><body><main>
<h1>Connect Claude to Digital Munshi</h1>
<p>Claude will be able to see your projects and update their stage, testing day and releases. It never sees passwords or backup codes, and can't delete anything.</p>
<p><small>You return to <b>${escape(returnsTo)}</b>. Only continue if you started this yourself.</small></p>
<button id="google">Approve with Google</button>
<form id="form">
  <input id="email" type="email" autocomplete="username" placeholder="Email" aria-label="Email" required>
  <input id="password" type="password" autocomplete="current-password" placeholder="Password" aria-label="Password" required>
  <button>Approve with email</button>
</form>
<button id="cancel" class="plain">Cancel</button>
<p id="message" role="alert"></p>
</main>
<script type="module" nonce="${nonce}">
  import { initializeApp } from '${FIREBASE_JS}/firebase-app.js';
  import { browserPopupRedirectResolver, connectAuthEmulator, GoogleAuthProvider, initializeAuth, inMemoryPersistence,
    signInWithEmailAndPassword, signInWithPopup } from '${FIREBASE_JS}/firebase-auth.js';
  const auth = initializeAuth(initializeApp(${settings}),
    { persistence: inMemoryPersistence, popupRedirectResolver: browserPopupRedirectResolver });
  ${emulator ? `connectAuthEmulator(auth, ${JSON.stringify(`http://${emulator}`)}, { disableWarnings: true });` : ''}
  const $ = (id) => document.getElementById(id);
  const buttons = document.querySelectorAll('button');
  async function send(body) {
    const answer = await fetch(location.pathname, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
    });
    const result = await answer.json().catch(() => ({}));
    if (!answer.ok) throw new Error(result.error || 'This sign-in has ended. Start again from Claude.');
    location.href = result.redirectTo;
  }
  async function act(action) {
    $('message').textContent = '';
    buttons.forEach((b) => { b.disabled = true; });
    try { await action(); } catch (e) {
      $('message').textContent = String(e.code || '').startsWith('auth/') ? 'Sign-in failed (' + e.code + ').' : e.message;
      buttons.forEach((b) => { b.disabled = false; });
    }
  }
  const approve = async (signIn) => send({ idToken: await (await signIn).user.getIdToken() });
  $('google').onclick = () => act(() => approve(signInWithPopup(auth, new GoogleAuthProvider())));
  $('form').onsubmit = (e) => {
    e.preventDefault();
    act(() => approve(signInWithEmailAndPassword(auth, $('email').value.trim(), $('password').value)));
  };
  $('cancel').onclick = () => act(() => send({ cancel: true }));
</script></body></html>`);
}

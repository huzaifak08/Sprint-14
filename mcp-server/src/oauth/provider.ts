import { generateKeyPairSync } from 'node:crypto';
import type { Firestore } from 'firebase-admin/firestore';
import Provider, { errors, type JWK } from 'oidc-provider';
import { CLIENT_ID, type Config, SCOPE } from '../config.ts';
import { firestoreAdapter } from './adapter.ts';

const HOUR = 60 * 60;
const DAY = 24 * HOUR;

/** The OAuth 2.1 server Claude signs in to: PKCE and rotating refresh tokens. */
export function createProvider(config: Config, db: Firestore): Provider {
  const provider = new Provider(config.publicUrl, {
    adapter: firestoreAdapter(db),
    clients: [{
      client_id: CLIENT_ID,
      client_name: 'Claude',
      token_endpoint_auth_method: 'none',
      grant_types: ['authorization_code', 'refresh_token'],
      response_types: ['code'],
      redirect_uris: config.redirectUris,
    }],
    // Required by the library, but unused: tokens are random strings, not
    // signed, so a new key at every start is fine.
    jwks: { keys: [generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ format: 'jwk' }) as JWK] },
    clientAuthMethods: ['none'],
    responseTypes: ['code'],
    scopes: ['offline_access'],
    pkce: { required: () => true },
    cookies: { keys: [config.cookieKey] },
    findAccount: (_ctx, id) => ({ accountId: id, claims: () => ({ sub: id }) }),
    interactions: { url: (_ctx, interaction) => `/interaction/${interaction.uid}` },
    features: {
      devInteractions: { enabled: false },
      userinfo: { enabled: false },
      rpInitiatedLogout: { enabled: false },
      revocation: { enabled: true, allowedPolicy: (_ctx, client, token) => token.clientId === client.clientId },
      resourceIndicators: {
        enabled: true,
        defaultResource: () => config.mcpUrl,
        useGrantedResource: () => true,
        getResourceServerInfo: (_ctx, resource) => {
          if (resource !== config.mcpUrl) throw new errors.InvalidTarget();
          return { scope: SCOPE, audience: config.mcpUrl, accessTokenFormat: 'opaque', accessTokenTTL: HOUR };
        },
      },
    },
    // Claude stays connected after the browser's sign-in has ended.
    expiresWithSession: () => false,
    issueRefreshToken: (_ctx, client) => client.grantTypeAllowed('refresh_token'),
    rotateRefreshToken: true,
    ttl: {
      AccessToken: HOUR,
      AuthorizationCode: 60,
      Interaction: 10 * 60,
      Session: 10 * 60,
      RefreshToken: 90 * DAY,
      Grant: 365 * DAY,
    },
    renderError: (ctx, out) => {
      ctx.type = 'text/plain';
      ctx.body = `Sign-in failed: ${out.error}. Start again from Claude.`;
    },
  });
  provider.proxy = true; // behind Cloud Run's https
  provider.on('server_error', (_ctx, e) => {
    console.error(JSON.stringify({ severity: 'ERROR', oauth: 'server_error', error: e.name }));
  });
  return provider;
}

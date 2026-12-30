import {
  createMcpExpressApp, getOAuthProtectedResourceMetadataUrl, type OAuthTokenVerifier, requireBearerAuth,
} from '@modelcontextprotocol/express';
import { toNodeHandler } from '@modelcontextprotocol/node';
import { createMcpHandler, OAuthError, OAuthErrorCode } from '@modelcontextprotocol/server';
import type { ErrorRequestHandler, Express } from 'express';
import { rateLimit } from 'express-rate-limit';
import type { Auth } from 'firebase-admin/auth';
import type { Firestore } from 'firebase-admin/firestore';
import { type Config, SCOPE } from './config.ts';
import { createProvider } from './oauth/provider.ts';
import { signInRoutes } from './oauth/sign_in.ts';
import { Owner } from './owner.ts';
import { ProjectStore } from './store.ts';
import { buildServer } from './tools.ts';

interface Services {
  config: Config;
  db: Firestore;
  auth: Auth;
  /** Tests set the date. */
  now?: () => Date;
}

const perMinute = (limit: number) => rateLimit({
  windowMs: 60_000, limit, standardHeaders: true, legacyHeaders: false, message: { error: 'Too many requests. Wait a minute.' },
});

export function createApp({ config, db, auth, now = () => new Date() }: Services): Express {
  const owner = new Owner(auth, config);
  const provider = createProvider(config, db);
  const { hostname } = new URL(config.publicUrl);

  const app = createMcpExpressApp({ host: '0.0.0.0', allowedHosts: [hostname], allowedOrigins: [hostname], jsonLimit: '64kb' });
  app.set('trust proxy', 1); // Cloud Run adds the caller's address
  app.disable('x-powered-by');

  app.get('/health', (_req, res) => {
    res.json({ ok: true });
  });

  // Tells Claude where to sign in (RFC 9728).
  app.get(['/.well-known/oauth-protected-resource/mcp', '/.well-known/oauth-protected-resource'], (_req, res) => {
    res.json({
      resource: config.mcpUrl,
      authorization_servers: [config.publicUrl],
      scopes_supported: [SCOPE],
      bearer_methods_supported: ['header'],
      resource_name: 'Digital Munshi projects',
    });
  });

  // Every request: a live token, made for this address, of the owner.
  const verifier: OAuthTokenVerifier = {
    async verifyAccessToken(token) {
      const found = await provider.AccessToken.find(token);
      if (!found || found.aud !== config.mcpUrl || !(await owner.is(found.accountId))) {
        throw new OAuthError(OAuthErrorCode.InvalidToken, 'Sign in again.');
      }
      return {
        token,
        clientId: found.clientId ?? '',
        scopes: [...found.scopes],
        expiresAt: found.exp,
        resource: new URL(config.mcpUrl),
        extra: { uid: found.accountId },
      };
    },
  };
  const signedIn = requireBearerAuth({
    verifier,
    requiredScopes: [SCOPE],
    resourceMetadataUrl: getOAuthProtectedResourceMetadataUrl(new URL(config.mcpUrl)),
    expectedResource: new URL(config.mcpUrl),
  });
  const mcp = toNodeHandler(createMcpHandler((ctx) => {
    const uid = ctx.authInfo?.extra?.uid;
    if (typeof uid !== 'string') throw new Error('Not signed in');
    return buildServer(new ProjectStore(db, uid, now));
  }));
  app.all('/mcp', perMinute(120), signedIn, (req, res) => void mcp(req, res, req.body));

  app.use('/interaction', perMinute(20));
  app.use(signInRoutes(provider, owner, config));
  app.use(perMinute(60), provider.callback());

  // Express would show the error's details.
  const onError: ErrorRequestHandler = (e, _req, res, next) => {
    if (res.headersSent) return next(e);
    const status = Number(e?.status ?? e?.statusCode) || 500;
    if (status >= 500) console.error(JSON.stringify({ severity: 'ERROR', error: e?.name ?? 'unknown' }));
    res.status(status).json({ error: status >= 500 ? 'Something went wrong.' : 'Bad request, or this sign-in has ended.' });
  };
  app.use(onError);
  return app;
}

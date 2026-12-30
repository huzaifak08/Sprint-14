export interface Config {
  /** The server's own address; also the OAuth issuer. */
  publicUrl: string;
  /** The MCP endpoint, which access tokens are issued for. */
  mcpUrl: string;
  port: number;
  ownerUid: string;
  ownerEmail: string;
  firebaseProject: string;
  firebaseApiKey: string;
  cookieKey: string;
  redirectUris: string[];
}

/** The one OAuth client: Claude. It has no secret, so PKCE is required. */
export const CLIENT_ID = 'digital-munshi';
export const SCOPE = 'projects';

const CLAUDE_CALLBACK = 'https://claude.ai/api/mcp/auth_callback';
/** Claude Code, when added there directly with --callback-port 8765. */
const CLAUDE_CODE_CALLBACK = 'http://localhost:8765/callback';

export function readConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const need = (name: string) => {
    const value = env[name]?.trim();
    if (!value) throw new Error(`${name} is not set (see .env.example)`);
    return value;
  };
  const publicUrl = new URL(need('PUBLIC_URL')).origin;
  if (!publicUrl.startsWith('https://') && new URL(publicUrl).hostname !== 'localhost') {
    throw new Error('PUBLIC_URL must be https');
  }
  const cookieKey = need('COOKIE_KEY');
  if (cookieKey.length < 32) throw new Error('COOKIE_KEY is too short');
  return {
    publicUrl,
    mcpUrl: `${publicUrl}/mcp`,
    port: Number(env.PORT || 8080),
    ownerUid: need('OWNER_UID'),
    ownerEmail: need('OWNER_EMAIL').toLowerCase(),
    firebaseProject: need('GOOGLE_CLOUD_PROJECT'),
    firebaseApiKey: need('FIREBASE_API_KEY'),
    cookieKey,
    redirectUris: [
      CLAUDE_CALLBACK,
      CLAUDE_CODE_CALLBACK,
      ...(env.EXTRA_REDIRECT_URIS ?? '').split(',').map((s) => s.trim()).filter(Boolean),
    ],
  };
}

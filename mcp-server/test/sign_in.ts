import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { CLIENT_ID } from '../src/config.ts';
import { idTokenOf } from './emulator.ts';

const CALLBACK = 'https://claude.ai/api/mcp/auth_callback';
type Json = Record<string, any>;

/** Follows Claude's sign-in up to the page, keeping cookies like a browser. */
export async function openSignIn(base: string, changes: Record<string, string | undefined> = {}) {
  const verifier = randomBytes(32).toString('base64url');
  const cookies = new Map<string, string>();
  const get = async (url: string, init: RequestInit = {}) => {
    const answer = await fetch(new URL(url, base), {
      ...init, redirect: 'manual',
      headers: { ...init.headers, cookie: [...cookies].map(([k, v]) => `${k}=${v}`).join('; ') },
    });
    for (const line of answer.headers.getSetCookie()) {
      const [, name, value] = /^([^=]+)=([^;]*)/.exec(line)!;
      if (value) cookies.set(name!, value);
      else cookies.delete(name!);
    }
    return answer;
  };
  const query = new URLSearchParams(Object.entries({
    client_id: CLIENT_ID, response_type: 'code', redirect_uri: CALLBACK, state: 's1', scope: 'projects offline_access',
    resource: `${base}/mcp`, code_challenge_method: 'S256',
    code_challenge: createHash('sha256').update(verifier).digest('base64url'), ...changes,
  }).filter((e): e is [string, string] => e[1] !== undefined));
  const start = await get(`/auth?${query}`);
  return { get, start, verifier, page: start.headers.get('location') ?? '' };
}

export const post = (body: Json): RequestInit => ({
  method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
});
export const tokenRequest = (base: string, body: Record<string, string>) => fetch(`${base}/token`, {
  method: 'POST', body: new URLSearchParams({ client_id: CLIENT_ID, ...body }),
});

/** Signs the owner in and returns Claude's tokens. */
export async function connect(base: string): Promise<Json> {
  const { get, page, verifier } = await openSignIn(base);
  const answer = await get(page, post({ idToken: await idTokenOf('owner') }));
  const { redirectTo } = (await answer.json()) as Json;
  const back = new URL((await get(redirectTo)).headers.get('location')!);
  assert.equal(back.origin + back.pathname, CALLBACK);
  assert.equal(back.searchParams.get('state'), 's1');
  assert.equal(back.searchParams.get('iss'), base);
  const tokens = await tokenRequest(base, {
    grant_type: 'authorization_code', code: back.searchParams.get('code')!, redirect_uri: CALLBACK,
    code_verifier: verifier, resource: `${base}/mcp`,
  });
  assert.equal(tokens.status, 200);
  return (await tokens.json()) as Json;
}

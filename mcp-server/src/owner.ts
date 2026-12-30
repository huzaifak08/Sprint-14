import type { Auth } from 'firebase-admin/auth';
import type { Config } from './config.ts';

/** Only the owner may use this server. */
export class Owner {
  readonly #auth: Auth;
  readonly #config: Config;

  constructor(auth: Auth, config: Config) {
    this.#auth = auth;
    this.#config = config;
  }

  /** Whether [uid] is the owner's account as it is now in Firebase. */
  async is(uid: string | undefined): Promise<boolean> {
    if (!uid || uid !== this.#config.ownerUid) return false;
    try {
      const user = await this.#auth.getUser(uid);
      return !user.disabled && user.emailVerified && user.email?.toLowerCase() === this.#config.ownerEmail;
    } catch (e) {
      if ((e as { code?: string }).code === 'auth/user-not-found') return false;
      throw e;
    }
  }

  /** The owner's user ID for a fresh Firebase sign-in, or null. */
  async signIn(idToken: string): Promise<string | null> {
    try {
      const token = await this.#auth.verifyIdToken(idToken, true);
      const fresh = Date.now() / 1000 - token.auth_time < 5 * 60;
      return fresh && (await this.is(token.uid)) ? token.uid : null;
    } catch {
      return null;
    }
  }
}

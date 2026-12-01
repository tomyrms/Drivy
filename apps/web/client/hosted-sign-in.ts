import { z } from 'zod';
import { request, RequestFailure } from './protocol';

/**
 * Sign-in on the identity provider's own pages (#501). The form of this origin uses the password grant, which
 * Keycloak refuses for an account with a pending required action (temporary password, profile to complete, e-mail
 * to verify). Only the provider's pages can resolve it; they come back to `/app/bff/callback` signed in.
 */
export const hostedSignInSchema = z.object({ url: z.url() });

/** Same allowed returns as the BFF (`returnPath` in `server/app.ts`): anything else comes back to `/app`. */
const returnPath = /^\/app\/(?:gestion(?:\/[0-9a-fA-F-]{36}(?:\/[a-z-]{1,40})?)?|ouvrir|operateur|plateforme(?:\/rejoindre)?)$/;
export function hostedReturnTo(pathname: string): string | undefined {
  const path = pathname.replace(/\/+$/, '');
  return returnPath.test(path) ? path : undefined;
}

export function accountSetupRequired(cause: unknown): boolean {
  return cause instanceof RequestFailure && cause.code === 'ACCOUNT_SETUP_REQUIRED';
}

/** Shown on the entry form after the provider's pages came back without a session (`/app?auth=…`). */
export function hostedSignInNotice(search: string): string | null {
  const auth = new URLSearchParams(search).get('auth');
  if (auth === 'expired') return 'La page de connexion a expiré. Réessayez.';
  if (auth === 'failed') return 'La connexion n’a pas abouti. Réessayez.';
  return null;
}

/** Asks the BFF for the provider's sign-in page, then leaves for it. Nothing typed here goes with it. */
export async function startHostedSignIn(csrf: string, options: { returnTo?: string | undefined; reauthenticate?: boolean },
  leave: (url: string) => void = url => window.location.assign(url)): Promise<void> {
  const body = { ...(options.returnTo ? { returnTo: options.returnTo } : {}), ...(options.reauthenticate ? { reauthenticate: true } : {}) };
  const { url } = await request('login', hostedSignInSchema, { csrf, body });
  leave(url);
}

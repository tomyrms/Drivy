import type { WebConfig } from './config.js';
import { identityUnreachable, type IdentityProvider } from './oidc.js';

/** The service was asked to stop while the identity provider was still awaited. */
export class StartupAborted extends Error { constructor() { super('STARTUP_ABORTED'); } }

export type IdentityStartupOptions = {
  create: (config: WebConfig) => Promise<IdentityProvider>;
  log: (line: string) => void;
  signal?: AbortSignal;
  /** First wait after a failed discovery; it doubles after each failure up to `maxDelayMs`. */
  initialDelayMs?: number;
  maxDelayMs?: number;
  sleep?: (milliseconds: number, signal?: AbortSignal) => Promise<void>;
};

export function abortableSleep(milliseconds: number, signal?: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) { reject(new StartupAborted()); return; }
    const stop = () => { clearTimeout(timer); reject(new StartupAborted()); };
    const timer = setTimeout(() => { signal?.removeEventListener('abort', stop); resolve(); }, milliseconds);
    signal?.addEventListener('abort', stop, { once: true });
  });
}

/** Wait doubling from the first delay and capped: 1, 2, 4, 8, 16, 30, 30 s… with the defaults. */
export function retryDelay(attempt: number, initialDelayMs: number, maxDelayMs: number): number {
  return Math.min(maxDelayMs, initialDelayMs * 2 ** Math.min(attempt - 1, 30));
}

/** Name of a failure that is safe for the journal: never a URL, a token or a response body. */
function failureKind(error: unknown): string {
  if (identityUnreachable(error)) return 'fournisseur injoignable';
  const code = error !== null && typeof error === 'object' ? (error as { code?: unknown }).code : undefined;
  return typeof code === 'string' && /^[A-Z0-9_]{1,64}$/.test(code) ? `réponse refusée (${code})` : 'réponse refusée';
}

/**
 * Discover the identity provider at start-up, again and again until it answers. After a power cut the web service
 * often starts before Keycloak: it waits instead of exiting, and it never listens without a complete identity
 * configuration. Only a stop request (`signal`) ends the wait, with `StartupAborted`.
 */
export async function connectIdentityProvider(config: WebConfig, options: IdentityStartupOptions): Promise<IdentityProvider> {
  const initialDelayMs = options.initialDelayMs ?? 1_000, maxDelayMs = options.maxDelayMs ?? 30_000;
  const sleep = options.sleep ?? abortableSleep;
  const issuer = new URL(config.issuer).origin;
  for (let attempt = 1; ; attempt += 1) {
    if (options.signal?.aborted) throw new StartupAborted();
    try {
      const identity = await options.create(config);
      if (attempt > 1) options.log(`Fournisseur d'identité joint après ${attempt} essais.`);
      return identity;
    } catch (error) {
      if (options.signal?.aborted) throw new StartupAborted();
      const delay = retryDelay(attempt, initialDelayMs, maxDelayMs);
      options.log(`Découverte OIDC impossible sur ${issuer} (essai ${attempt}, ${failureKind(error)}) ; `
        + `nouvel essai dans ${Math.ceil(delay / 1000)} s. Le web n'écoute pas tant que l'identité manque.`);
      await sleep(delay, options.signal);
    }
  }
}

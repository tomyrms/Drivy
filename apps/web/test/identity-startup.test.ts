import { randomBytes } from 'node:crypto';
import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { afterEach, describe, expect, it } from 'vitest';
import type { WebConfig } from '../server/config.js';
import { connectIdentityProvider, retryDelay, StartupAborted } from '../server/identity-startup.js';
import { createIdentityProvider, type IdentityProvider } from '../server/oidc.js';

const config = (issuer: string): WebConfig => ({ origin: 'http://127.0.0.1:3002', apiBaseURL: 'http://127.0.0.1:3000',
  issuer, clientId: 'drivy-web', clientSecret: randomBytes(32).toString('hex'), development: true,
  host: '127.0.0.1', port: 3002 });
const provider = {} as IdentityProvider;
const unreachable = () => Object.assign(new TypeError('fetch failed'), { cause: { code: 'ECONNREFUSED' } });

let server: Server | undefined;
afterEach(async () => { await new Promise<void>(resolve => server ? server.close(() => resolve()) : resolve()); server = undefined; });

describe('découverte OIDC au démarrage du web', () => {
  it('attend un délai croissant et plafonné', () => {
    expect([1,2,3,4,5,6,7,50].map(attempt => retryDelay(attempt, 1_000, 30_000)))
      .toEqual([1_000,2_000,4_000,8_000,16_000,30_000,30_000,30_000]);
  });

  it('réessaie tant que Keycloak est indisponible puis rend le fournisseur, avec un journal sans secret', async () => {
    const failures = [unreachable(), unreachable(), Object.assign(new Error('bad'), { status: 503 }), unreachable(), unreachable(), unreachable()];
    const waits: number[] = [], lines: string[] = [];
    let calls = 0;
    const settings = config('http://127.0.0.1:8080/identity/realms/drivy');
    const identity = await connectIdentityProvider(settings, {
      create: async () => { calls += 1; const failure = failures.shift(); if (failure) throw failure; return provider; },
      log: line => lines.push(line), sleep: async milliseconds => { waits.push(milliseconds); } });
    expect(identity).toBe(provider);
    expect(calls).toBe(7);
    expect(waits).toEqual([1_000,2_000,4_000,8_000,16_000,30_000]);
    expect(lines[0]).toBe("Découverte OIDC impossible sur http://127.0.0.1:8080 (essai 1, fournisseur injoignable) ; "
      + "nouvel essai dans 1 s. Le web n'écoute pas tant que l'identité manque.");
    expect(lines.at(-1)).toBe("Fournisseur d'identité joint après 7 essais.");
    expect(lines.join('\n')).not.toContain(settings.clientSecret);
    expect(lines.join('\n')).not.toContain('realms');
  });

  it('nomme un refus du fournisseur sans en recopier le message', async () => {
    const lines: string[] = [];
    let calls = 0;
    await connectIdentityProvider(config('https://drivy.example/identity/realms/drivy'), {
      create: async () => { calls += 1; if (calls === 1) throw Object.assign(new Error('jeton=abc'), { code: 'OAUTH_INVALID_RESPONSE' }); return provider; },
      log: line => lines.push(line), sleep: async () => {} });
    expect(lines[0]).toContain('essai 1, réponse refusée (OAUTH_INVALID_RESPONSE)');
    expect(lines.join('\n')).not.toContain('abc');
  });

  it("s'interrompt sur demande d'arrêt pendant l'attente, sans rendre de configuration", async () => {
    const stop = new AbortController();
    const waiting = connectIdentityProvider(config('http://127.0.0.1:8080/realms/drivy'), {
      create: async () => { throw unreachable(); }, log: () => {}, signal: stop.signal, initialDelayMs: 60_000 });
    setTimeout(() => stop.abort(), 20);
    await expect(waiting).rejects.toBeInstanceOf(StartupAborted);
  });

  it('découvre un vrai point OIDC qui ne répond qu\'au quatrième essai', async () => {
    let requests = 0;
    server = createServer((request, response) => {
      requests += 1;
      if (requests === 1) { request.socket.destroy(); return; }
      if (requests === 2) { response.writeHead(503).end(); return; }
      if (requests === 3) { response.writeHead(404).end(); return; }
      const issuer = `http://127.0.0.1:${(server!.address() as AddressInfo).port}/realms/drivy`;
      expect(request.url).toBe('/realms/drivy/.well-known/openid-configuration');
      response.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify({ issuer,
        authorization_endpoint: `${issuer}/protocol/openid-connect/auth`, token_endpoint: `${issuer}/protocol/openid-connect/token`,
        jwks_uri: `${issuer}/protocol/openid-connect/certs`, response_types_supported: ['code'],
        subject_types_supported: ['public'], id_token_signing_alg_values_supported: ['RS256'] }));
    });
    await new Promise<void>(resolve => server!.listen(0, '127.0.0.1', resolve));
    const issuer = `http://127.0.0.1:${(server.address() as AddressInfo).port}/realms/drivy`;
    const lines: string[] = [];
    const identity = await connectIdentityProvider(config(issuer), { create: createIdentityProvider,
      log: line => lines.push(line), initialDelayMs: 5, maxDelayMs: 20 });
    expect(requests).toBe(4);
    expect(lines).toHaveLength(4);
    expect(lines.slice(0, 2).every(line => line.includes('fournisseur injoignable'))).toBe(true);
    expect(lines[2]).toContain('réponse refusée');
    expect(lines[3]).toBe("Fournisseur d'identité joint après 4 essais.");
    const { url } = await identity.begin();
    expect(url.startsWith(`${issuer}/protocol/openid-connect/auth?`)).toBe(true);
  });
});

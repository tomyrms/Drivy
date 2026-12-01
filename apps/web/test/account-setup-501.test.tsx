import { randomBytes, randomUUID } from 'node:crypto';
import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { renderToStaticMarkup } from 'react-dom/server';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { buildWebApp } from '../server/app.js';
import type { WebConfig } from '../server/config.js';
import { AccountSetupRequired, accountSetupRequired, createIdentityProvider, InvalidCredentials, type IdentityProvider } from '../server/oidc.js';
import { SessionStore, type Tokens } from '../server/session.js';
import type { AnonymousGateway } from '../server/upstream.js';
import { accountSetupRequired as clientSetupRequired, hostedReturnTo, hostedSignInNotice, startHostedSignIn } from '../client/hosted-sign-in.js';
import { RequestFailure } from '../client/protocol.js';
import { identityConfirmationMessage } from '../client/identity-confirmation-model.js';
import { entryFailureMessage, hostedReturnFor } from '../client/portal/entry/entry-model.js';
import { AccountSetupNotice } from '../client/portal/entry/account-entry-panel.js';

// Données synthétiques : aucune personne réelle, aucun secret écrit dans le dépôt.
const chosenSecret = `Aa1!${randomUUID()}`;
const temporarySecret = `Tmp!${randomUUID()}`;
const config: WebConfig = { origin: 'https://drivy.example.test', apiBaseURL: 'https://api.example.test', issuer: 'https://identity.example.test/realms/drivy',
  clientId: 'drivy-web', clientSecret: randomBytes(32).toString('hex'), development: false, host: '127.0.0.1', port: 3002 };
const keycloakRefusal = (description: string) => ({ error: 'invalid_grant', error_description: description });

let server: Server | undefined;
const apps: Awaited<ReturnType<typeof buildWebApp>>[] = [];
afterEach(async () => {
  vi.unstubAllGlobals();
  await Promise.all(apps.splice(0).map(app => app.close()));
  await new Promise<void>(resolve => server ? server.close(() => resolve()) : resolve()); server = undefined;
});

/** Keycloak simulé par HTTP : découverte puis point de jeton qui répond comme un vrai realm au password grant. */
async function keycloak(answer: (body: URLSearchParams) => { status: number; body: unknown }) {
  server = createServer((request, response) => {
    const issuer = `http://127.0.0.1:${(server!.address() as AddressInfo).port}/realms/drivy`;
    if (request.url === '/realms/drivy/.well-known/openid-configuration') {
      response.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify({ issuer,
        authorization_endpoint: `${issuer}/protocol/openid-connect/auth`, token_endpoint: `${issuer}/protocol/openid-connect/token`,
        jwks_uri: `${issuer}/protocol/openid-connect/certs`, response_types_supported: ['code'],
        subject_types_supported: ['public'], id_token_signing_alg_values_supported: ['RS256'] }));
      return;
    }
    let raw = '';
    request.on('data', chunk => { raw += chunk; });
    request.on('end', () => {
      const result = answer(new URLSearchParams(raw));
      response.writeHead(result.status, { 'content-type': 'application/json' }).end(JSON.stringify(result.body));
    });
  });
  await new Promise<void>(resolve => server!.listen(0, '127.0.0.1', resolve));
  const issuer = `http://127.0.0.1:${(server.address() as AddressInfo).port}/realms/drivy`;
  return createIdentityProvider({ ...config, origin: 'http://127.0.0.1:3002', issuer, development: true });
}

describe('fournisseur : une action requise n’est pas un mauvais mot de passe (#501)', () => {
  it('distingue « Account is not fully set up » d’un refus d’identifiants', async () => {
    const identity = await keycloak(body => body.get('password') === temporarySecret
      ? { status: 400, body: keycloakRefusal('Account is not fully set up') }
      : { status: 401, body: keycloakRefusal('Invalid user credentials') });
    await expect(identity.password('admin@example.test', temporarySecret)).rejects.toBeInstanceOf(AccountSetupRequired);
    await expect(identity.password('admin@example.test', 'faux')).rejects.toBeInstanceOf(InvalidCredentials);
  });

  it('ne reconnaît l’action requise que sur ce refus précis', () => {
    expect(accountSetupRequired(keycloakRefusal('Account is not fully set up'))).toBe(true);
    expect(accountSetupRequired(keycloakRefusal('Invalid user credentials'))).toBe(false);
    expect(accountSetupRequired(keycloakRefusal('Account disabled'))).toBe(false);
    expect(accountSetupRequired({ error: 'unauthorized_client', error_description: 'Account is not fully set up' })).toBe(false);
    expect(accountSetupRequired(null)).toBe(false);
    expect(accountSetupRequired('Account is not fully set up')).toBe(false);
  });
});

async function harness(anonymous: AnonymousGateway = vi.fn()) {
  const tokens: Tokens = { accessToken: randomBytes(32).toString('base64url'), refreshToken: randomBytes(32).toString('base64url'), expiresAt: Date.now() + 300_000,
    principal: { subject: randomUUID(), displayName: 'Responsable Recette', email: 'admin@example.test', emailVerified: true, authenticatedAt: Math.floor(Date.now() / 1000) } };
  const identity: IdentityProvider = {
    begin: vi.fn(async () => ({ transaction: { state: randomUUID(), nonce: randomUUID(), verifier: randomUUID(), expiresAt: Date.now() + 300_000 },
      url: `${config.issuer}/protocol/openid-connect/auth?client_id=drivy-web` })),
    complete: vi.fn(async () => tokens), refresh: vi.fn(async () => tokens), revoke: vi.fn(async () => {}),
    password: vi.fn(async (_username: string, value: string) => {
      if (value === temporarySecret) throw new AccountSetupRequired();
      if (value !== chosenSecret) throw new InvalidCredentials();
      return tokens;
    }) };
  const store = new SessionStore();
  const app = await buildWebApp({ config, identity, store, anonymousGateway: anonymous, gateway: vi.fn(async () => ({ status: 200, body: { data: { memberships: [] } } })) });
  apps.push(app);
  let cookie = '', csrf = (await app.inject({ url: '/app/bff/session' })).json().csrfToken as string;
  const post = async (url: string, payload: Record<string, unknown> = {}) => {
    const response = await app.inject({ method: 'POST', url, payload, headers: { cookie, origin: config.origin, 'x-csrf-token': csrf } });
    const set = response.headers['set-cookie']; const created = (Array.isArray(set) ? set.find(item => item.includes('session=')) : set)?.split(';')[0] ?? '';
    if (created.includes('=') && !created.endsWith('=')) cookie = created;
    csrf = (await app.inject({ url: '/app/bff/session', headers: { cookie } })).json().csrfToken;
    return response;
  };
  return { app, identity, post, cookie: () => cookie, session: () => store.get(cookie.split('=')[1]), status: () => app.inject({ url: '/app/bff/session', headers: { cookie } }) };
}

describe('BFF : un mot de passe temporaire mène à la page du fournisseur (#501)', () => {
  it('répond ACCOUNT_SETUP_REQUIRED sans ouvrir de session, puis propose la page hébergée', async () => {
    const h = await harness();
    const refused = await h.post('/app/bff/password-login', { email: 'admin@example.test', password: temporarySecret });
    expect(refused.statusCode).toBe(403);
    expect(refused.json().code).toBe('ACCOUNT_SETUP_REQUIRED');
    expect(refused.body).not.toContain(temporarySecret);
    expect((await h.status()).json()).toMatchObject({ authenticated: false });
    // Un vrai mauvais mot de passe reste « incorrect ».
    const wrong = await h.post('/app/bff/password-login', { email: 'admin@example.test', password: 'faux' });
    expect(wrong.statusCode).toBe(401); expect(wrong.json().code).toBe('INVALID_CREDENTIALS');
    const hosted = await h.post('/app/bff/login', {});
    expect(hosted.statusCode, hosted.body).toBe(200);
    expect(hosted.json().url).toMatch(/^https:\/\/identity\.example\.test\/realms\/drivy\/protocol\/openid-connect\/auth\?/);
    expect(h.session()?.login).toBeDefined();
  });

  it('au retour de la page hébergée, la personne est connectée et revient à l’ouverture de son école', async () => {
    const h = await harness();
    await h.post('/app/bff/password-login', { email: 'admin@example.test', password: temporarySecret });
    expect((await h.post('/app/bff/login', { returnTo: hostedReturnFor('SCHOOL_OPENING') })).statusCode).toBe(200);
    const state = h.session()!.login!.state;
    const back = await h.app.inject({ url: `/app/bff/callback?code=recette&state=${state}`, headers: { cookie: h.cookie() } });
    expect(back.statusCode).toBe(302); expect(back.headers.location).toBe('/app/ouvrir');
    const name = h.cookie().split('=')[0]!; const set = back.headers['set-cookie'];
    const cookie = (Array.isArray(set) ? set.find(item => item.startsWith(`${name}=`)) : set)!.split(';')[0]!;
    expect((await h.app.inject({ url: '/app/bff/session', headers: { cookie } })).json()).toMatchObject({ authenticated: true });
  });

  it('la confirmation d’identité signale la même étape au lieu d’un refus', async () => {
    const h = await harness();
    expect((await h.post('/app/bff/password-login', { email: 'admin@example.test', password: chosenSecret })).statusCode).toBe(200);
    const refused = await h.post('/app/bff/reauthenticate', { email: 'admin@example.test', password: temporarySecret });
    expect(refused.statusCode).toBe(403); expect(refused.json().code).toBe('ACCOUNT_SETUP_REQUIRED');
    expect((await h.status()).json()).toMatchObject({ authenticated: true });
  });

  it('un compte créé avec un code qui doit d’abord finaliser son compte garde ce code pour après la page hébergée', async () => {
    const anonymous = vi.fn<AnonymousGateway>(async () => ({ status: 201, body: { data: { kind: 'SCHOOL_OPENING', email: 'admin@example.test' } } }));
    const h = await harness(anonymous);
    const created = await h.post('/app/bff/accounts', { code: 'ABCD-EFGH', firstName: 'Responsable', lastName: 'Recette', email: 'admin@example.test', password: temporarySecret });
    expect(created.statusCode).toBe(403); expect(created.json().code).toBe('ACCOUNT_SETUP_REQUIRED');
    expect(h.session()?.tokens).toBeUndefined();
    expect(h.session()?.opening?.token).toBe('ABCD-EFGH');
  });
});

describe('client : message clair et parcours (#501)', () => {
  it('n’affiche jamais « incorrect » pour une action requise', () => {
    const cause = new RequestFailure('ACCOUNT_SETUP_REQUIRED', 403);
    expect(clientSetupRequired(cause)).toBe(true);
    expect(clientSetupRequired(new RequestFailure('INVALID_CREDENTIALS', 401))).toBe(false);
    expect(identityConfirmationMessage(cause)).toBe('Votre compte a une étape à finaliser, par exemple choisir votre propre mot de passe.');
    expect(entryFailureMessage(cause)).not.toMatch(/incorrect/i);
  });

  it('présente l’étape à finaliser avec une seule action', () => {
    const markup = renderToStaticMarkup(<AccountSetupNotice busy={false} onContinue={() => undefined} />);
    expect(markup).toContain('Finalisez votre compte');
    expect(markup).toContain('choisir votre propre mot de passe');
    expect(markup).toMatch(/<button[^>]*>Continuer<\/button>/);
    expect(markup).not.toMatch(/incorrect/i);
  });

  it('demande la page hébergée au BFF puis la quitte pour elle, sans rien envoyer de la saisie', async () => {
    const origin = 'https://drivy.example.test';
    vi.stubGlobal('window', { location: { origin } });
    const fetch = vi.fn(async () => ({ status: 200, ok: true, url: `${origin}/app/bff/login`, headers: new Headers({ 'content-type': 'application/json' }),
      json: async () => ({ url: 'https://drivy.example.test/identity/realms/drivy/protocol/openid-connect/auth?client_id=drivy-web' }) }));
    vi.stubGlobal('fetch', fetch);
    const leave = vi.fn();
    await startHostedSignIn('csrf-recette', { returnTo: '/app/ouvrir' }, leave);
    expect(fetch.mock.calls[0]![1]).toMatchObject({ method: 'POST', headers: { 'X-CSRF-Token': 'csrf-recette' }, body: '{"returnTo":"/app/ouvrir"}' });
    expect(leave).toHaveBeenCalledWith('https://drivy.example.test/identity/realms/drivy/protocol/openid-connect/auth?client_id=drivy-web');
    await startHostedSignIn('csrf-recette', { returnTo: undefined, reauthenticate: true }, leave);
    expect((fetch.mock.calls[1] as unknown[])[1]).toMatchObject({ body: '{"reauthenticate":true}' });
  });

  it('ne demande que les retours acceptés par le BFF', () => {
    expect(hostedReturnTo(`/app/gestion/${randomUUID()}/agenda`)).toMatch(/^\/app\/gestion\//);
    expect(hostedReturnTo('/app/ouvrir/')).toBe('/app/ouvrir');
    expect(hostedReturnTo('/app/')).toBeUndefined();
    expect(hostedReturnTo('/ailleurs')).toBeUndefined();
    expect(hostedReturnFor('SCHOOL_OPENING')).toBe('/app/ouvrir');
    expect(hostedReturnFor('LEARNER_INVITATION')).toBeUndefined();
    expect(hostedReturnFor(null)).toBeUndefined();
  });

  it('explique un retour de la page hébergée sans session', () => {
    expect(hostedSignInNotice('?auth=failed')).toBe('La connexion n’a pas abouti. Réessayez.');
    expect(hostedSignInNotice('?auth=expired')).toBe('La page de connexion a expiré. Réessayez.');
    expect(hostedSignInNotice('?auth=autre')).toBeNull();
    expect(hostedSignInNotice('')).toBeNull();
  });
});

import { afterEach, expect, test, vi } from 'vitest';
import { randomBytes, randomUUID } from 'node:crypto';
import { buildWebApp } from '../server/app.js';
import { SessionStore, type Tokens } from '../server/session.js';
import type { IdentityProvider } from '../server/oidc.js';
import { allowedPlatformRequest, type PlatformGateway, type PlatformRequest } from '../server/platform-routes.js';
import { invoicesPath, type InvoiceQuery } from '../client/portal/platform/invoice-query.js';

// R01-T05 (#457) : filtres de l'onglet Factures (école, période, échéance) côté navigateur et relais. Tout est synthétique.
const config = { origin: 'https://drivy.example.invalid', apiBaseURL: 'https://drivy.example.invalid/refonte', issuer: 'https://identity.example.invalid/realm',
  clientId: 'drivy-web', clientSecret: randomBytes(32).toString('hex'), development: false, host: '127.0.0.1', port: 3002 };
const apps: Awaited<ReturnType<typeof buildWebApp>>[] = [];
afterEach(async () => { await Promise.all(apps.splice(0).map(app => app.close())); vi.unstubAllGlobals(); });
const allInvoices: InvoiceQuery = { status: 'ALL', kind: 'ALL', sendStatus: 'ALL', settlement: 'ALL', overdue: false,
  clientId: 'ALL', periodFrom: '', periodTo: '', dueFrom: '', dueTo: '' };
const secret = () => randomBytes(32).toString('base64url');

async function harness(platformGateway: PlatformGateway) {
  const now = Date.now(), store = new SessionStore();
  const tokens = (): Tokens => ({ accessToken: secret(), expiresAt: now + 300_000, principal: { subject: 'synthetic-operator-account', displayName: 'Opérateur synthétique', email: 'o@example.invalid', emailVerified: true } });
  const identity: IdentityProvider = { begin: vi.fn(async () => ({ transaction: { state: secret(), nonce: secret(), verifier: secret(), expiresAt: now + 300_000 }, url: 'https://identity.example.invalid/auth' })),
    complete: vi.fn(async () => tokens()), password: vi.fn(async () => tokens()), refresh: vi.fn(async () => tokens()), revoke: vi.fn(async () => {}) };
  const gateway = vi.fn(async () => ({ status: 403, body: { code: 'IDENTITY_NOT_LINKED' } }));
  const app = await buildWebApp({ config, identity, store, platformGateway, gateway }); apps.push(app);
  let cookie = '', csrf = (await app.inject({ url: '/app/bff/session' })).json().csrfToken as string;
  const cookieFrom = (value: unknown) => (Array.isArray(value) ? value[0] : value)?.toString().split(';')[0] ?? '';
  const post = async (path: string, body: unknown) => {
    const response = await app.inject({ method: 'POST', url: `/app/bff/${path}`, payload: body as never, headers: { cookie, origin: config.origin, 'x-csrf-token': csrf } });
    if (response.headers['set-cookie']) { cookie = cookieFrom(response.headers['set-cookie']); csrf = (await app.inject({ url: '/app/bff/session', headers: { cookie } })).json().csrfToken; }
    return response;
  };
  const login = async () => {
    const start = await post('login', { returnTo: '/app/plateforme' }); expect(start.statusCode).toBe(200);
    const state = store.get(cookie.split('=')[1])!.login!.state;
    const response = await app.inject({ url: `/app/bff/callback?code=synthetic&state=${state}`, headers: { cookie } });
    cookie = cookieFrom(response.headers['set-cookie']);
    csrf = (await app.inject({ url: '/app/bff/session', headers: { cookie } })).json().csrfToken;
  };
  return { login, post, get: (path: string) => app.inject({ url: `/app/bff/${path}`, headers: { cookie } }) };
}

test('le navigateur envoie école, période et échéance, jamais une date incomplète', () => {
  const clientId = randomUUID();
  expect(invoicesPath(allInvoices)).toBe('platform/invoices?limit=25');
  const path = invoicesPath({ ...allInvoices, clientId, periodFrom: '2026-01-01', periodTo: '2026-03-31', dueFrom: '2026-02-01', dueTo: '2026-02-28' }, 25);
  const query = new URL(path, 'https://drivy.example.invalid/app/bff/').searchParams;
  expect(Object.fromEntries(query)).toEqual({ limit: '25', offset: '25', clientId, from: '2026-01-01', to: '2026-03-31', dueFrom: '2026-02-01', dueTo: '2026-02-28' });
  // Une saisie partielle ou effacée ne filtre pas : la liste ne repart jamais avec une borne que le relais refuserait.
  expect(invoicesPath({ ...allInvoices, periodFrom: '2026-1', dueTo: '' })).toBe('platform/invoices?limit=25');
});

test('liste fermée : les bornes d’échéance sont des jours, une seule fois chacune', () => {
  const ok = (request: PlatformRequest) => allowedPlatformRequest(request);
  const clientId = randomUUID();
  for (const query of [`clientId=${clientId}`, 'from=2026-01-01&to=2026-03-31', 'dueFrom=2026-02-01', 'dueTo=2026-02-28', 'dueFrom=2026-02-01&dueTo=2026-02-28&status=ISSUED',
    `clientId=${clientId}&from=2026-01-01&to=2026-01-31&dueFrom=2026-01-01&dueTo=2026-01-31&limit=25&offset=25`])
    expect(ok({ method: 'GET', path: `/v1/platform/invoices?${query}` }), query).toBe(true);
  for (const query of ['dueFrom=demain', 'dueTo=2026-2-28', 'dueFrom=2026-02-01&dueFrom=2026-02-02', 'dueTo=', 'clientId=pas-un-uuid', 'echeance=2026-02-01'])
    expect(ok({ method: 'GET', path: `/v1/platform/invoices?${query}` }), query).toBe(false);
});

test('le relais reconstruit la requête des factures et refuse une borne invalide sans appeler l’API', async () => {
  const calls: PlatformRequest[] = [], clientId = randomUUID();
  const h = await harness(async command => {
    calls.push(structuredClone(command));
    return { status: 200, body: { data: { items: [], total: 0, limit: 25, offset: 0, today: '2026-12-01' } } };
  });
  await h.login();
  const shown = await h.get(`platform/invoices?limit=25&clientId=${clientId.toUpperCase()}&from=2026-01-01&to=2026-03-31&dueFrom=2026-02-01&dueTo=2026-02-28`);
  expect(shown.statusCode).toBe(200); expect(shown.json().data.total).toBe(0);
  const relayed = new URL(calls.at(-1)!.path, 'https://drivy.example.invalid');
  expect(relayed.pathname).toBe('/v1/platform/invoices');
  expect(Object.fromEntries(relayed.searchParams)).toEqual({ clientId, from: '2026-01-01', to: '2026-03-31', dueFrom: '2026-02-01', dueTo: '2026-02-28', limit: '25' });
  for (const bad of ['dueFrom=demain', 'dueTo=2026-2-28', 'echeance=2026-02-01', 'clientId=pas-un-uuid']) {
    const before = calls.length; expect((await h.get(`platform/invoices?${bad}`)).statusCode, bad).toBe(400); expect(calls).toHaveLength(before);
  }
});

test('le relais conserve la confirmation d’aperçu et exige sa présence pour demander l’envoi', async () => {
  const path = `platform/clients/${randomUUID()}/invoices/${randomUUID()}/delivery`;
  const calls: PlatformRequest[] = [];
  const previewToken = 'ab'.repeat(32);
  const h = await harness(async command => {
    calls.push(command);
    if (command.method === 'GET') return { status: 200, body: { data: {
      to: 'ecole@example.invalid', subject: 'Facture de recette', text: 'Bonjour', fileName: 'facture.pdf',
      paymentMode: 'QR', amount: 40_000, resend: true, uncertain: true, ready: true, previewToken, problems: [],
    } } };
    return { status: 409, body: { code: 'INVOICE_DELIVERY_PREVIEW_CHANGED' } };
  });
  await h.login();
  const seen = await h.get(`${path}/preview`);
  expect(seen.statusCode).toBe(200);
  expect(seen.headers['cache-control']).toBe('no-store');
  expect(seen.json().data.previewToken).toBe(previewToken);
  expect(seen.json().data.uncertain).toBe(true);

  const body = { operationId: randomUUID(), version: 4, confirm: true, resend: false };
  expect((await h.post(path, body)).statusCode).toBe(400);
  expect(calls).toHaveLength(1);
  const stale = await h.post(path, { ...body, previewToken });
  expect(stale.statusCode).toBe(409);
  expect(stale.json().code).toBe('INVOICE_DELIVERY_PREVIEW_CHANGED');
  expect(calls[1]).toMatchObject({ path: `/v1/${path}`, ifMatch: '"4"', body: { operationId: body.operationId, confirm: true, resend: false, previewToken } });
});

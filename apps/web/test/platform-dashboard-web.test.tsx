import { randomBytes } from 'node:crypto';
import { createElement } from 'react';
import { renderToString } from 'react-dom/server';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { buildWebApp } from '../server/app.js';
import { SessionStore, type Tokens } from '../server/session.js';
import type { IdentityProvider } from '../server/oidc.js';
import { allowedPlatformRequest, type PlatformGateway } from '../server/platform-routes.js';
import {
  contributes, metricSum, metricTotal, platformDashboardResult, type DashboardMetric, type PlatformDashboard,
} from '../client/platform-dashboard-model.js';
import { DashboardSection, monthlyText } from '../client/portal/platform/dashboard-section.js';
import type { DashboardFilters, PlatformDashboardState } from '../client/portal/platform/use-platform-dashboard.js';
import { previewDashboard } from '../client/portal/preview/families/platform-dashboard.js';

// R01-T10 (#462) côté web : détail de chaque indicateur égal à son total, états distincts (échec, zéro, manquant, gratuit), relais fermé.

const dashboard = () => platformDashboardResult.parse({ serverTime: '2026-11-22T08:00:00.000Z', data: structuredClone(previewDashboard) }).data;
const metrics: DashboardMetric[] = ['invoiced', 'credited', 'collected', 'regularized', 'outstanding', 'overdue', 'monthly', 'terminations', 'renewals', 'trials'];
const noFilters: DashboardFilters = { query: '', situation: null, metric: null, onlyActions: false };

function state(patch: Partial<PlatformDashboardState>): PlatformDashboardState {
  return {
    preset: 'month', range: { from: '2026-11-01', to: '2026-11-22' }, filters: noFilters, setFilters: () => {}, data: null, readAt: null, status: 'idle',
    read: async () => {}, choosePreset: () => {}, chooseRange: () => {}, reset: () => {}, ...patch,
  };
}
const render = (patch: Partial<PlatformDashboardState>) => renderToString(createElement(DashboardSection, { dashboard: state(patch), busy: false, openClient: () => {} }))
  .replace(/<!-- -->/g, '').replace(/ | /g, ' ');

describe('#462 : détail des indicateurs', () => {
  it('l’aperçu respecte le contrat et chaque total égale la somme des écoles qui y contribuent', () => {
    const data = dashboard();
    for (const metric of metrics) {
      const rows = data.clients.filter(item => contributes(metric, item, data));
      expect(metricSum(metric, rows, data), metric).toBe(metricTotal(metric, data.totals));
    }
    expect(data.clients.filter(item => item.actions.length > 0)).toHaveLength(data.totals.withActions);
    expect(data.clients.reduce((sum, item) => sum + (item.members?.learners ?? 0), 0)).toBe(data.totals.learners);
  });

  it('la mensualité distingue montant, gratuité, pause, manque et absence', () => {
    const row = dashboard().clients[0]!;
    expect(monthlyText({ ...row, monthly: 9_000, monthlyState: 'DEFINED' })).toMatch(/90\.00/);
    expect(monthlyText({ ...row, monthly: 0, monthlyState: 'FREE' })).toBe('Offert');
    expect(monthlyText({ ...row, monthly: null, monthlyState: 'PAUSED' })).toBe('En pause');
    expect(monthlyText({ ...row, monthly: null, monthlyState: 'MISSING' })).toBe('À compléter');
    expect(monthlyText({ ...row, monthly: null, monthlyState: 'NONE' })).toBe('—');
    // Une gratuité ne compte pas dans le revenu mensuel ; une mensualité manquante non plus, et elle reste visible.
    const data = dashboard();
    expect(metricSum('monthly', [{ ...row, monthly: 0, monthlyState: 'FREE' }, { ...row, monthly: null, monthlyState: 'MISSING' }], data)).toBe(0);
  });
});

describe('#462 : rendu', () => {
  it('nomme la section du tableau de bord par son titre de niveau 2', () => {
    const html = render({ status: 'loading' });
    expect(html).toMatch(/<section [^>]*aria-labelledby="platform-dashboard-title"[^>]*><h2 id="platform-dashboard-title">Tableau de bord<\/h2>/);
  });

  it('une requête échouée n’affiche aucun montant', () => {
    const html = render({ status: 'failed' });
    expect(html).toContain('Tableau de bord indisponible');
    expect(html).toContain('Réessayer');
    expect(html).not.toMatch(/CHF|0\.00/);
  });

  it('un vrai zéro affiche des montants nuls et « Aucune école »', () => {
    const zero = <T extends object>(value: T) => Object.fromEntries(Object.keys(value).map(key => [key, 0])) as T;
    const empty: PlatformDashboard = { ...dashboard(), clients: [], truncated: false, situations: zero(dashboard().situations), preparations: zero(dashboard().preparations),
      totals: Object.fromEntries(Object.keys(dashboard().totals).map(key => [key, 0])) as PlatformDashboard['totals'] };
    const html = render({ status: 'ready', data: empty, readAt: '2026-11-22T08:00:00.000Z' });
    expect(html).toContain('Aucune école.');
    expect(html).toMatch(/0\.00 CHF/);
    expect(html).toContain('Toutes 0');
    expect(html).not.toContain('indisponible');
  });

  it('les lignes montrent situations, effectifs, actions et résiliation prévue, sans aucune personne', () => {
    const html = render({ status: 'ready', data: dashboard(), readAt: '2026-11-22T08:00:00.000Z' });
    for (const text of ['Offert', 'En pause', 'Relance non remise', 'École à ouvrir', 'Résiliation · ', '3 moniteurs · 42 élèves', 'Moniteurs', 'Élèves', 'Résiliations prévues'])
      expect(html, text).toContain(text);
    expect(html).toContain('1 offert · 1 en pause');
  });

  it('un indicateur choisi liste les écoles qui y contribuent avec leur somme', () => {
    const data = dashboard();
    const html = render({ status: 'ready', data, readAt: '2026-11-22T08:00:00.000Z', filters: { ...noFilters, metric: 'outstanding' } });
    expect(html).toMatch(/Restant dû · 2 écoles · 360\.00 CHF/);
    expect(html).toContain('Auto-école Bel-Air');
    expect(html).not.toContain('Auto-école des Pins');
    expect(html).toContain('Tout afficher');
  });

  it('pendant une relecture, les chiffres restent et l’écran l’annonce', () => {
    const html = render({ status: 'loading', data: dashboard(), readAt: '2026-11-22T08:00:00.000Z' });
    expect(html).toContain('aria-busy="true"');
    expect(html).toContain('Actualisation…');
  });
});

describe('#462 : relais du tableau de bord', () => {
  const config = { origin: 'https://drivy.example.invalid', apiBaseURL: 'https://drivy.example.invalid/refonte', issuer: 'https://identity.example.invalid/realm',
    clientId: 'drivy-web', clientSecret: randomBytes(32).toString('hex'), development: false, host: '127.0.0.1', port: 3002 };
  const apps: Awaited<ReturnType<typeof buildWebApp>>[] = [];
  afterEach(async () => { await Promise.all(apps.splice(0).map(app => app.close())); });
  const secret = () => randomBytes(32).toString('base64url');

  async function harness(platformGateway: PlatformGateway) {
    const now = Date.now(), store = new SessionStore();
    const tokens = (): Tokens => ({ accessToken: secret(), expiresAt: now + 300_000, principal: { subject: 'synthetic-operator-account', displayName: 'Opérateur synthétique', email: 'o@example.invalid', emailVerified: true } });
    const identity: IdentityProvider = { begin: vi.fn(async () => ({ transaction: { state: secret(), nonce: secret(), verifier: secret(), expiresAt: now + 300_000 }, url: 'https://identity.example.invalid/auth' })),
      complete: vi.fn(async () => tokens()), password: vi.fn(async () => tokens()), refresh: vi.fn(async () => tokens()), revoke: vi.fn(async () => {}) };
    const app = await buildWebApp({ config, identity, store, platformGateway, gateway: vi.fn(async () => ({ status: 403, body: { code: 'IDENTITY_NOT_LINKED' } })) });
    apps.push(app);
    const cookieFrom = (value: unknown) => (Array.isArray(value) ? value[0] : value)?.toString().split(';')[0] ?? '';
    let cookie = '', csrf = (await app.inject({ url: '/app/bff/session' })).json().csrfToken as string;
    const start = await app.inject({ method: 'POST', url: '/app/bff/login', payload: { returnTo: '/app/plateforme' }, headers: { cookie, origin: config.origin, 'x-csrf-token': csrf } });
    cookie = cookieFrom(start.headers['set-cookie']);
    const state = store.get(cookie.split('=')[1])!.login!.state;
    cookie = cookieFrom((await app.inject({ url: `/app/bff/callback?code=synthetic&state=${state}`, headers: { cookie } })).headers['set-cookie']);
    csrf = (await app.inject({ url: '/app/bff/session', headers: { cookie } })).json().csrfToken;
    return (path: string) => app.inject({ url: `/app/bff/${path}`, headers: { cookie } });
  }
  const payload = () => ({ data: structuredClone(previewDashboard), requestId: 'synthetic', serverTime: '2026-11-22T08:00:00.000Z' });

  it('relaie la période et la réponse complète, effectifs et nouveaux compteurs compris', async () => {
    const gateway = vi.fn<PlatformGateway>(async () => ({ status: 200, body: payload() }));
    const get = await harness(gateway);
    const response = await get('platform/dashboard?from=2026-11-01&to=2026-11-22');
    expect(response.statusCode, response.body).toBe(200);
    expect(response.json().data.totals).toMatchObject({ monthlyFree: 1, terminationsUpcoming: 1, instructors: 9, learners: 80 });
    expect(gateway).toHaveBeenCalledWith(expect.objectContaining({ method: 'GET', path: '/v1/platform/dashboard?from=2026-11-01&to=2026-11-22' }), expect.any(String));
    expect(allowedPlatformRequest({ method: 'GET', path: '/v1/platform/dashboard?from=2026-11-01&to=2026-11-22' })).toBe(true);
    expect(allowedPlatformRequest({ method: 'GET', path: '/v1/platform/dashboard?from=2026-11-01' })).toBe(false);
  });

  it('ne laisse passer aucun champ hors liste, même une donnée de personne', async () => {
    const leaked = payload();
    (leaked.data.clients[0] as Record<string, unknown>).learnerNames = ['Personne Synthétique'];
    const get = await harness(vi.fn<PlatformGateway>(async () => ({ status: 200, body: leaked })));
    const response = await get('platform/dashboard?from=2026-11-01&to=2026-11-22');
    expect(response.statusCode).not.toBe(200);
    expect(response.body).not.toContain('Personne Synthétique');
  });

  it('une API indisponible reste un échec, jamais des zéros', async () => {
    const get = await harness(vi.fn<PlatformGateway>(async () => ({ status: 503, body: { code: 'SERVICE_UNAVAILABLE' } })));
    const response = await get('platform/dashboard?from=2026-11-01&to=2026-11-22');
    expect(response.statusCode).toBe(503);
    expect(response.body).not.toContain('totals');
  });
});

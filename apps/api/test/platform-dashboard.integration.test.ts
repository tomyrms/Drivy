import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { Pool } from 'pg';
import { buildApp } from '../src/app.js';
import type { Identity } from '../src/auth.js';
import { ApiError } from '../src/errors.js';
import { zurichDay } from '../src/platform-commercial-model.js';
import { dashboardEnvelope } from '../src/platform-dashboard-contract.js';
import { fixtureIds as id, seedFixtures } from '../scripts/fixtures.js';
import { freshDatabase, issuer, prepareSchool, seedPlatformOperator } from './support/harness.js';

/**
 * R01-T10 (#462) sur PostgreSQL réelle : droits relus au serveur, période bornée, zéro réel distinct d'une condition manquante, revenu mensuel
 * contractuel avec remise, totaux égaux à la somme des lignes, prochaines actions.
 * Définitions de chaque compteur (essai, gratuité, résiliation prévue, suspension), réconciliation avec la vue facturation de la fiche, relecture après
 * règlement, deux opérateurs, isolation des données d'école. Jeu d'essai synthétique ; IBAN : exemple publié de la norme.
 */
let pool: Pool, app: ReturnType<typeof buildApp>;
const A = 'op-a';
const verifyToken = async (header: string | undefined): Promise<Identity> => {
  if (!header?.startsWith('Bearer ')) throw new ApiError(401, 'AUTHENTICATION_REQUIRED', 'Connexion requise.');
  return { issuer, subject: header.slice(7) };
};
const call = (subject: string, method: 'GET' | 'POST', url: string, body?: Record<string, unknown>, version?: number) => app.inject({
  method, url, headers: {
    authorization: `Bearer ${subject}`,
    ...(body?.operationId ? { 'idempotency-key': String(body.operationId) } : {}),
    ...(version ? { 'if-match': `"${version}"` } : {}),
  },
  ...(body ? { payload: body } : {}),
} as never) as unknown as Promise<{ statusCode: number; body: string; json: () => any }>;

const today = () => zurichDay(new Date());
const read = async (from = today(), to = today()) => {
  const response = await call(A, 'GET', `/v1/platform/dashboard?from=${from}&to=${to}`);
  expect(response.statusCode, response.body).toBe(200);
  expect(dashboardEnvelope.safeParse(response.json()).success, response.body).toBe(true);
  return response.json().data;
};
const terms = { initialAmount: 50_000, initialDiscount: 10_000, monthlyAmount: 9_900, recurringDiscount: 900, recurringDiscountMonths: null, paymentTermDays: 30, suspensionBilling: 'CONTINUE' };
const issuerFields = {
  legalName: 'Drivy Exemple Sàrl', street: 'Rue de l’Exemple 1', postalCode: '1000', city: 'Lausanne', country: 'CH', email: 'facturation@example.invalid',
  iban: 'CH93 0076 2011 6238 5295 7', taxMode: 'NONE', vatNumber: null, taxRateBp: null, pricesIncludeTax: null, taxNote: 'TVA non applicable',
};
async function commercial(clientId: string, path: string, body: Record<string, unknown>) {
  const version = (await call(A, 'GET', `/v1/platform/clients/${clientId}/commercial`)).json().data.version as number;
  const response = await call(A, 'POST', `/v1/platform/clients/${clientId}/commercial${path}`, { operationId: randomUUID(), ...body }, version);
  expect(response.statusCode, response.body).toBeLessThan(300);
  return response.json().data;
}
/** Une école synthétique de plus : une fiche ne se relie qu'à une école. */
async function newSchool() {
  const schoolId = randomUUID();
  await pool.query("INSERT INTO drivy.school(id,name,status,contact_email) VALUES ($1,$2,'ACTIVE','contact@example.invalid')", [schoolId, `Auto-école ${schoolId.slice(0, 8)}`]);
  return schoolId;
}
async function offeredClient(schoolId: string = id.schoolA) {
  const created = await call(A, 'POST', '/v1/platform/clients', { operationId: randomUUID(), displayName: 'Auto-école des Lilas', contactName: 'Marie Exemple',
    contactEmail: 'marie@example.invalid', billingStreet: 'Rue des Lilas 2', billingPostalCode: '1200', billingCity: 'Genève', billingCountry: 'CH', schoolId });
  expect(created.statusCode, created.body).toBe(201);
  const clientId = created.json().data.id as string;
  const offer = await call(A, 'POST', '/v1/platform/offers', { operationId: randomUUID(), name: `Complète ${randomUUID().slice(0, 8)}`, modules: ['MESSAGING'] });
  expect(offer.statusCode, offer.body).toBe(201);
  const rights = (await call(A, 'GET', `/v1/platform/clients/${clientId}/entitlements`)).json().data;
  const assigned = await call(A, 'POST', `/v1/platform/clients/${clientId}/assignments`, { operationId: randomUUID(), offerId: offer.json().data.id }, rights.version);
  expect(assigned.statusCode, assigned.body).toBe(201);
  return clientId;
}
async function paidClient(conditions: Record<string, unknown> = terms, schoolId: string = id.schoolA) {
  const clientId = await offeredClient(schoolId);
  await commercial(clientId, '/terms', conditions);
  await commercial(clientId, '/paid-start', { startsOn: today(), confirm: true });
  return clientId;
}
async function bill(clientId: string, path: string, body: Record<string, unknown>) {
  const version = (await call(A, 'GET', `/v1/platform/clients/${clientId}/billing`)).json().data.version as number;
  return call(A, 'POST', `/v1/platform/clients/${clientId}${path}`, { operationId: randomUUID(), ...body }, version);
}
const addDays = (day: string, days: number) => new Date(Date.parse(`${day}T12:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
const rowOf = (data: any, clientId: string) => {
  const row = (data.clients as any[]).find(item => item.id === clientId);
  expect(row, JSON.stringify(data)).toBeDefined();
  return row;
};
const kinds = (row: any) => (row.actions as any[]).map(action => action.kind);
async function setIssuer() {
  const version = (await call(A, 'GET', '/v1/platform/billing/issuer')).json().data.version as number;
  expect((await call(A, 'POST', '/v1/platform/billing/issuer', { operationId: randomUUID(), ...issuerFields }, version)).statusCode).toBeLessThan(300);
}
/** Montant initial émis (40 000 centimes nets). */
async function issuedInitial(clientId: string) {
  const draft = await bill(clientId, '/invoices', { kind: 'INITIAL' });
  expect(draft.statusCode, draft.body).toBe(201);
  const invoiceId = draft.json().data.invoices.find((item: any) => item.status === 'DRAFT').id as string;
  const issued = await bill(clientId, `/invoices/${invoiceId}/issue`, { confirm: true });
  expect(issued.statusCode, issued.body).toBe(200);
  return invoiceId;
}
/** Échéance passée, déclencheurs suspendus : seule façon de simuler une dette ancienne dans une base qui fige l'émis. */
async function setDue(invoiceId: string, dueOn: string) {
  const db = await pool.connect();
  try {
    await db.query('BEGIN');
    await db.query('ALTER TABLE drivy.platform_invoice DISABLE TRIGGER USER');
    await db.query('UPDATE drivy.platform_invoice SET due_on=$2::date, issued_on=least(issued_on, $2::date - 30) WHERE id=$1', [invoiceId, dueOn]);
    await db.query('ALTER TABLE drivy.platform_invoice ENABLE TRIGGER USER');
    await db.query('COMMIT');
  } catch (error) { await db.query('ROLLBACK'); throw error; } finally { db.release(); }
}
const pay = (clientId: string, amount: number, allocations: { invoiceId: string; amount: number }[] = []) => bill(clientId, '/payments', {
  amount, currency: 'CHF', receivedOn: today(), method: 'BANK_TRANSFER', reference: null, note: null, allocations, spread: false, confirmDuplicate: false,
});
/** Le détail d'une ligne : factures émises et règlements de la fiche, tels que sa vue facturation les affiche. */
async function reconcile(row: any, from: string, to: string) {
  const response = await call(A, 'GET', `/v1/platform/clients/${row.id}/billing`);
  expect(response.statusCode, response.body).toBe(200);
  const view = response.json().data;
  const issued = (view.invoices as any[]).filter(invoice => invoice.status === 'ISSUED');
  const inPeriod = issued.filter(invoice => invoice.issuedOn >= from && invoice.issuedOn <= to);
  const sum = (items: any[], pick: (item: any) => number) => items.reduce((total, item) => total + pick(item), 0);
  expect(row.invoiced).toBe(sum(inPeriod.filter(invoice => invoice.kind !== 'CREDIT_NOTE'), invoice => invoice.total));
  expect(row.credited).toBe(sum(inPeriod.filter(invoice => invoice.kind === 'CREDIT_NOTE'), invoice => invoice.total));
  const recorded = (view.payments as any[]).filter(payment => payment.status === 'RECORDED' && payment.receivedOn >= from && payment.receivedOn <= to);
  expect(row.collected).toBe(sum(recorded, payment => payment.amount));
  expect(row.outstanding).toBe(view.debt.outstanding);
  expect(row.outstanding).toBe(sum(issued.filter(invoice => invoice.kind !== 'CREDIT_NOTE'), invoice => invoice.settlement?.balance ?? 0));
  expect(row.overdue).toBe(view.debt.overdueAmount);
}

beforeAll(async () => {
  pool = await freshDatabase();
  app = buildApp({ pool, verifyToken, cursorSecret: 'platform-dashboard-synthetic-secret-32-characters' });
});
beforeEach(async () => {
  await pool.query(`TRUNCATE drivy.platform_billing_issuer, drivy.platform_billing_activation, drivy.platform_invoice, drivy.platform_invoice_counter, drivy.platform_payment,
    drivy.platform_payment_allocation, drivy.platform_payment_regularization, drivy.person, drivy.school, drivy.platform_operator, drivy.platform_operation,
    drivy.platform_audit_event, drivy.platform_operator_invitation, drivy.platform_offer, drivy.platform_offer_assignment, drivy.platform_module_adjustment,
    drivy.platform_commercial_terms, drivy.platform_trial_change, drivy.platform_paid_start, drivy.platform_commercial_request, drivy.platform_termination_decision,
    drivy.platform_commercial_notice, drivy.platform_dunning_policy, drivy.platform_dunning_exception, drivy.platform_dunning_step, drivy.platform_commercial_suspension,
    drivy.platform_commercial_alert CASCADE`);
  await pool.query('INSERT INTO drivy.platform_dunning_policy DEFAULT VALUES ON CONFLICT (singleton) DO NOTHING');
  await seedFixtures(pool, issuer);
  await seedPlatformOperator(pool, A, { displayName: 'Camille Exemple' });
  await prepareSchool(pool);
});
afterAll(async () => { await app?.close(); await pool?.end(); });

describe('tableau de bord commercial', () => {
  it('refuse une personne qui n’est pas opérateur et une période invalide', async () => {
    const refused = await call('demo-instructor', 'GET', `/v1/platform/dashboard?from=${today()}&to=${today()}`);
    expect(refused.statusCode, refused.body).toBe(403);
    expect((await call(A, 'GET', '/v1/platform/dashboard?from=2026-02-01&to=2026-01-01')).statusCode).toBe(400);
    expect((await call(A, 'GET', '/v1/platform/dashboard?from=2024-01-01&to=2026-01-01')).statusCode).toBe(400);
    expect((await call(A, 'GET', `/v1/platform/dashboard?from=${today()}`)).statusCode).toBe(400);
  });

  it('rend de vrais zéros sans aucune école', async () => {
    const data = await read();
    expect(data.clients).toEqual([]);
    expect(data.totals).toMatchObject({ clients: 0, invoiced: 0, collected: 0, outstanding: 0, monthly: 0, monthlyMissing: 0 });
  });

  it('calcule le revenu mensuel avec sa remise, hors montant initial', async () => {
    const clientId = await paidClient();
    const data = await read();
    expect(data.totals).toMatchObject({ monthly: 9_000, monthlyClients: 1, invoiced: 0 });
    expect(data.clients.find((item: any) => item.id === clientId)).toMatchObject({ situation: 'ACTIVE', monthly: 9_000, monthlyState: 'DEFINED' });
  });

  it('distingue une mensualité manquante d’un zéro et l’annonce comme action', async () => {
    const clientId = await paidClient();
    // Les routes et la base refusent ce cas après un début payant : on simule une donnée ancienne pour vérifier que l'écran ne la présente pas comme un zéro.
    const db = await pool.connect();
    try {
      await db.query('BEGIN');
      await db.query("SET LOCAL session_replication_role='replica'");
      await db.query('UPDATE drivy.platform_commercial_terms SET monthly_amount=NULL,recurring_discount=0 WHERE client_id=$1', [clientId]);
      await db.query('COMMIT');
    } finally { db.release(); }
    const data = await read();
    const row = data.clients.find((item: any) => item.id === clientId);
    expect(row).toMatchObject({ monthly: null, monthlyState: 'MISSING' });
    expect(data.totals.monthlyMissing).toBe(1);
    expect(row.actions.map((action: any) => action.kind)).toContain('TERMS_MISSING');
  });

  it('lit une fiche aux conditions incomplètes avant tout début payant', async () => {
    const clientId = await offeredClient();
    await commercial(clientId, '/terms', { ...terms, recurringDiscountMonths: 2, suspensionBilling: null });
    const row = rowOf(await read(), clientId);
    expect(row).toMatchObject({ monthly: null, monthlyState: 'NONE' });
  });

  it('garde des totaux égaux à la somme des lignes', async () => {
    const version = (await call(A, 'GET', '/v1/platform/billing/issuer')).json().data.version as number;
    expect((await call(A, 'POST', '/v1/platform/billing/issuer', { operationId: randomUUID(), ...issuerFields }, version)).statusCode).toBeLessThan(300);
    const clientId = await paidClient();
    const draft = await bill(clientId, '/invoices', { kind: 'INITIAL' });
    expect(draft.statusCode, draft.body).toBe(201);
    const invoiceId = draft.json().data.invoices.find((item: any) => item.status === 'DRAFT').id as string;
    expect((await bill(clientId, `/invoices/${invoiceId}/issue`, { confirm: true })).statusCode).toBe(200);
    const payment = await bill(clientId, '/payments', { amount: 10_000, currency: 'CHF', receivedOn: today(), method: 'BANK_TRANSFER', reference: null, note: null,
      allocations: [{ invoiceId, amount: 10_000 }], spread: false, confirmDuplicate: false });
    expect(payment.statusCode, payment.body).toBe(201);
    const data = await read();
    for (const key of ['invoiced', 'collected', 'outstanding', 'overdue'] as const) {
      expect(data.totals[key], key).toBe(data.clients.reduce((sum: number, item: any) => sum + item[key], 0));
    }
    expect(data.totals).toMatchObject({ invoiced: 40_000, collected: 10_000, outstanding: 30_000 });
    // Hors période, le flux disparaît ; la dette du jour reste.
    const past = await read('2020-01-01', '2020-12-31');
    expect(past.totals).toMatchObject({ invoiced: 0, collected: 0, outstanding: 30_000 });
  });

  it('se réconcilie avec les factures et règlements de la fiche ; un règlement relu retire le retard sans rien annoncer d’avance', async () => {
    await setIssuer();
    const clientId = await paidClient();
    const invoiceId = await issuedInitial(clientId);
    await setDue(invoiceId, addDays(today(), -20));
    const from = addDays(today(), -60), to = today();
    const before = await read(from, to);
    const row = rowOf(before, clientId);
    expect(row).toMatchObject({ invoiced: 40_000, outstanding: 40_000, overdue: 40_000, collected: 0 });
    // Le montant initial émis est facturé, mais il n'entre pas dans le revenu mensuel récurrent.
    expect(row).toMatchObject({ monthly: 9_000, monthlyState: 'DEFINED' });
    expect(before.totals.monthly).toBe(9_000);
    expect(row.actions.find((action: any) => action.kind === 'OVERDUE')).toMatchObject({ amount: 40_000, count: 1, onDate: addDays(today(), -20) });
    await reconcile(row, from, to);
    // Un règlement refusé n'écrit rien : la relecture rend exactement le même tableau.
    expect((await pay(clientId, 0)).statusCode).toBe(400);
    expect(await read(from, to)).toEqual(before);
    // Un règlement partiel durable : solde baissé, retard toujours là.
    expect((await pay(clientId, 15_000, [{ invoiceId, amount: 15_000 }])).statusCode).toBe(201);
    const partial = rowOf(await read(from, to), clientId);
    expect(partial).toMatchObject({ collected: 15_000, outstanding: 25_000, overdue: 25_000 });
    expect(kinds(partial)).toContain('OVERDUE');
    await reconcile(partial, from, to);
    // Le solde : plus de retard, plus d'action, totaux égaux à la somme des lignes.
    expect((await pay(clientId, 25_000, [{ invoiceId, amount: 25_000 }])).statusCode).toBe(201);
    const after = await read(from, to);
    const settled = rowOf(after, clientId);
    expect(settled).toMatchObject({ collected: 40_000, outstanding: 0, overdue: 0 });
    expect(kinds(settled)).not.toContain('OVERDUE');
    expect(after.totals).toMatchObject({ collected: 40_000, outstanding: 0, overdue: 0, overdueInvoices: 0 });
    await reconcile(settled, from, to);
  });

  it('donne le même résultat aux deux opérateurs pour la même période', async () => {
    await seedPlatformOperator(pool, 'op-b', { displayName: 'Dominique Exemple' });
    await setIssuer();
    const clientId = await paidClient();
    await issuedInitial(clientId);
    const from = addDays(today(), -30), to = today();
    const first = await read(from, to);
    const response = await call('op-b', 'GET', `/v1/platform/dashboard?from=${from}&to=${to}`);
    expect(response.statusCode, response.body).toBe(200);
    expect(response.json().data).toEqual(first);
  });

  it('suit une définition pour l’essai, la gratuité, la résiliation prévue et la suspension en pause', async () => {
    // Essai : aucune mensualité contractuelle, ni comptée ni manquante.
    const trialId = await offeredClient(await newSchool());
    await commercial(trialId, '/trial/start', { startsAt: new Date().toISOString(), endsAt: `${addDays(today(), 10)}T22:00:00.000Z` });
    // Gratuité explicite : mensualité à zéro ; puis remise totale, même gratuité.
    const freeId = await paidClient({ ...terms, monthlyAmount: 0, recurringDiscount: 0 }, await newSchool());
    const discountedId = await paidClient({ ...terms, recurringDiscount: 9_900 }, await newSchool());
    // Résiliation prévue : la mensualité reste due jusqu'à sa date.
    const leavingId = await paidClient(terms, await newSchool());
    const recorded = await commercial(leavingId, '/requests', { kind: 'TERMINATION', requestedOn: today() });
    const requestId = recorded.requests.find((item: any) => item.kind === 'TERMINATION').id as string;
    await commercial(leavingId, `/requests/${requestId}/decision`, { status: 'ACCEPTED', effectiveOn: addDays(today(), 45) });
    // Suspension avec facturation en pause.
    const pausedId = await paidClient({ ...terms, suspensionBilling: 'PAUSE' }, await newSchool());
    const dunningVersion = (await call(A, 'GET', `/v1/platform/clients/${pausedId}/dunning`)).json().data.version as number;
    const suspended = await call(A, 'POST', `/v1/platform/clients/${pausedId}/dunning/suspensions`,
      { operationId: randomUUID(), cause: 'MANUAL', reason: 'Décision de recette' }, dunningVersion);
    expect(suspended.statusCode, suspended.body).toBe(201);

    const data = await read();
    expect(rowOf(data, trialId)).toMatchObject({ situation: 'TRIAL', monthlyState: 'NONE', monthly: null });
    expect(rowOf(data, freeId)).toMatchObject({ situation: 'ACTIVE', monthlyState: 'FREE', monthly: 0 });
    expect(rowOf(data, discountedId)).toMatchObject({ situation: 'ACTIVE', monthlyState: 'FREE', monthly: 0 });
    expect(rowOf(data, leavingId)).toMatchObject({ situation: 'ACTIVE', monthlyState: 'DEFINED', monthly: 9_000, terminationOn: addDays(today(), 45) });
    expect(rowOf(data, pausedId)).toMatchObject({ situation: 'SUSPENDED', monthlyState: 'PAUSED', monthly: null });
    // Seule la résiliation prévue paie une mensualité ; les frais initiaux n'y entrent jamais.
    expect(data.totals).toMatchObject({
      monthly: 9_000, monthlyClients: 1, monthlyFree: 2, monthlyPaused: 1, monthlyMissing: 0, terminationsUpcoming: 1, trialsEndingSoon: 1,
    });
    expect(data.situations).toMatchObject({ TRIAL: 1, ACTIVE: 3, SUSPENDED: 1 });
    // Une gratuité n'est pas une condition manquante.
    expect(kinds(rowOf(data, freeId))).not.toContain('TERMS_MISSING');
  });

  it('annonce une relance non remise comme action', async () => {
    const clientId = await paidClient();
    expect(kinds(rowOf(await read(), clientId))).not.toContain('REMINDER_FAILED');
    await pool.query(`INSERT INTO drivy.platform_commercial_alert (client_id, kind, dedupe_key, on_date) VALUES ($1, 'DELIVERY_FAILED', $2, $3::date)`,
      [clientId, `dashboard:${clientId}`, today()]);
    expect(rowOf(await read(), clientId).actions.find((action: any) => action.kind === 'REMINDER_FAILED')).toMatchObject({ count: 1, onDate: today() });
    await pool.query(`UPDATE drivy.platform_commercial_alert SET status='RESOLVED', resolved_at=now(), resolved_cause='OBSOLETE' WHERE client_id=$1`, [clientId]);
    expect(kinds(rowOf(await read(), clientId))).not.toContain('REMINDER_FAILED');
  });

  it('compte les effectifs sans exposer personne et n’ouvre aucune donnée d’école à l’opérateur', async () => {
    const clientId = await paidClient();
    const expected = (await pool.query(`SELECT count(*) FILTER (WHERE 'INSTRUCTOR' = ANY(roles))::int AS instructors,
      count(*) FILTER (WHERE 'LEARNER' = ANY(roles))::int AS learners FROM drivy.membership WHERE school_id=$1 AND status='ACTIVE'`, [id.schoolA])).rows[0];
    expect(expected.learners).toBeGreaterThan(0);
    const response = await call(A, 'GET', `/v1/platform/dashboard?from=${today()}&to=${today()}`);
    expect(response.statusCode, response.body).toBe(200);
    const data = response.json().data;
    expect(rowOf(data, clientId).members).toEqual(expected);
    expect(data.totals).toMatchObject(expected);
    // Aucun nom ni identifiant de personne, d'élève, d'adhésion ou de formation dans la réponse.
    for (const value of ['Alice Exemple', 'Noé Exemple', 'Alex Moniteur', id.alice, id.bob, id.instructor, id.aliceLearner, id.bobLearner, id.aliceMember, id.aliceTraining])
      expect(response.body, value).not.toContain(value);
    // Une fiche sans école rattachée n'a pas d'effectif connu : null, pas zéro.
    const orphan = await call(A, 'POST', '/v1/platform/clients', { operationId: randomUUID(), displayName: 'École sans espace' });
    expect(orphan.statusCode, orphan.body).toBe(201);
    expect(rowOf(await read(), orphan.json().data.id).members).toBeNull();
    // Le tableau n'ouvre rien d'autre : l'opérateur reste refusé sur les élèves, les leçons et la messagerie de l'école.
    for (const url of [`/v1/schools/${id.schoolA}/learners`, `/v1/schools/${id.schoolA}/learners/${id.aliceLearner}`,
      `/v1/schools/${id.schoolA}/lessons/${randomUUID()}`, `/v1/schools/${id.schoolA}/messaging`]) {
      const refused = await call(A, 'GET', url);
      expect([403, 404], `${url} ${refused.statusCode}`).toContain(refused.statusCode);
    }
  });
});

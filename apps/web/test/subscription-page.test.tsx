import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it } from 'vitest';
import { ConsoleContext, type ConsoleContextValue } from '../client/console/context';
import type { Member } from '../client/protocol';
import { RequestFailure } from '../client/protocol';
import { downloadProblem, SubscriptionBody } from '../client/portal/subscription/subscription-page';
import { chfAmount, civilLabel, invoiceFileName, type SchoolSubscription, type SubscriptionInvoice, type SubscriptionRequest } from '../client/subscription-model';

/**
 * R01-T08 (#460) : premier affichage de l'espace abonnement du responsable, pour chaque état que la page doit garder utilisable.
 * Le serveur reste seul juge des droits et des montants ; ces rendus prouvent que l'écran montre ce que la vue lui donne, sans le recalculer.
 * Exécuté le 1er décembre 2026. Données synthétiques.
 */
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const schoolId = uuid(90);
const today = '2026-11-22';
const membership = (roles: Member['roles']): Member => ({ membershipId: uuid(91), schoolId, schoolName: 'École du Léman', roles, grants: [], accessEpoch: 1 });
const context = (): ConsoleContextValue => {
  const member = membership(['ADMIN']);
  return { schoolId, me: { personId: uuid(92), displayName: 'Responsable Exemple', version: 1, memberships: [member] }, membership: member,
    school: { id: schoolId, schoolId, version: 1, name: 'École du Léman', timeZone: 'Europe/Zurich', status: 'ACTIVE', contactEmail: 'ecole@example.test', contactPhone: null,
      configurationVersion: 1, modules: { gpsEnabled: false, packsEnabled: false, collectiveCoursesEnabled: false, courseOffersVisibleByDefault: false } } as ConsoleContextValue['school'],
    canConfigureCatalog: false, drafts: new Map(), reloadSchool: async () => undefined, csrf: () => 'csrf', refreshCsrf: async () => 'csrf', navigate: () => undefined, login: () => undefined };
};
const terms = { currency: 'CHF' as const, initialAmount: 50_000, initialDiscount: 10_000, initialDueOn: null, monthlyAmount: 9_900, recurringDiscount: 900,
  recurringDiscountMonths: null, paymentTermDays: 30, effectiveFrom: '2026-11-01' };
const base: SchoolSubscription = {
  hasClient: true, today, contact: { name: 'Drivy Exemple', email: 'contact@example.invalid' }, lifecycle: 'PAID', state: 'OFFER_ACTIVE', restriction: null, trial: null,
  paidStartsOn: '2026-11-01', terminationOn: null, nextPeriodStart: '2026-12-01', nextDueOn: '2026-12-01', offer: { name: 'Essentiel', effectiveAt: '2026-11-01T00:00:00.000Z' },
  scheduledOffer: null, modules: [{ code: 'MESSAGING', inOffer: true, entitled: true }, { code: 'COLLECTIVE_COURSES', inOffer: false, entitled: false }],
  terms, scheduledTerms: null, debt: { outstanding: 40_000, overdueAmount: 0, overdueCount: 0, oldestOverdueDueOn: null, unallocated: 0 },
  invoices: [], payments: [], requests: [], availableOffers: [], notices: [], dunning: null, version: 1,
};
const invoice = (patch: Partial<SubscriptionInvoice> = {}): SubscriptionInvoice => ({
  id: uuid(2), kind: 'INITIAL', number: '2026-0007', periodStart: null, periodEnd: null, issuedOn: '2026-11-01', dueOn: '2026-12-01', taxAmount: 0, total: 40_000,
  creditsInvoiceNumber: null, settlement: { state: 'UNPAID', allocated: 0, credited: 0, balance: 40_000, overdue: false }, hasDocument: true, ...patch,
});
const request = (patch: Partial<SubscriptionRequest> = {}): SubscriptionRequest => ({
  id: uuid(1), kind: 'TERMINATION', status: 'RECEIVED', source: 'SCHOOL', requestedOn: '2026-11-20', requestedOfferId: null, requestedOfferName: null, requestedModules: [],
  desiredOn: '2026-12-31', details: null, response: null, effectiveOn: null, decidedAt: null, version: 1, createdAt: '2026-11-20T09:00:00.000Z', revisions: [], ...patch,
});
const render = (data: SchoolSubscription) =>
  renderToStaticMarkup(<ConsoleContext.Provider value={context()}><SubscriptionBody data={data} reload={() => undefined} /></ConsoleContext.Provider>);
/** Texte visible, entités décodées : les montants s'écrivent avec des espaces insécables. */
const text = (html: string) => html.replace(/<[^>]+>/g, ' ').replace(/&#x27;/g, '\'').replace(/&amp;/g, '&').replace(/\s+/g, ' ');
const compact = (value: string) => value.replace(/\s+/g, '');

describe('espace abonnement : relevé et factures', () => {
  it('sans fiche client : « Aucun abonnement », le contact Drivy reste joignable, aucune action ni facture', () => {
    const html = render({ ...base, hasClient: false, lifecycle: 'NONE', terms: null, debt: null, offer: null, modules: [] });
    expect(html).toContain('Aucun abonnement');
    expect(html).toContain('mailto:contact@example.invalid');
    expect(html).not.toContain('Changer d’offre');
    expect(html).not.toContain('Factures');
  });

  it('état vide : aucune facture, aucun règlement, aucune demande, sans texte explicatif', () => {
    const html = render({ ...base, debt: { ...base.debt!, outstanding: 0 } });
    for (const empty of ['Aucune facture', 'Aucun règlement', 'Aucune demande']) expect(html).toContain(empty);
    expect(html).not.toContain('role="alert"');
  });

  it('les montants affichés sont ceux de la vue : initial et mensualité nets de remise, solde dû et montant de la facture', () => {
    const page = compact(text(render({ ...base, invoices: [invoice()] })));
    expect(page).toContain(compact(`Montant initial ${chfAmount(40_000)}`));
    expect(page).toContain(compact(`Mensualité ${chfAmount(9_000)}`));
    expect(page).toContain(compact(`Solde dû ${chfAmount(40_000)}`));
    expect(page).toContain(compact(`Prochaine échéance ${civilLabel('2026-12-01')}`));
    expect(page).toContain(compact(`2026-0007 ${chfAmount(40_000)}`));
  });

  it('une remise temporaire laisse lisibles le tarif remisé et le tarif au-delà des premières périodes', () => {
    const page = compact(text(render({ ...base, today: '2027-02-01', terms: { ...terms, recurringDiscountMonths: 2 } })));
    expect(page).toContain(compact(`Mensualité ${chfAmount(9_900)} ${chfAmount(9_000)} sur les 2 premières périodes`));
  });

  it('une offre et des conditions programmées montrent leur date et les nouveaux montants', () => {
    const page = compact(text(render({ ...base,
      scheduledOffer: { name: 'Intégrale', effectiveAt: '2026-12-01T00:00:00.000Z' },
      scheduledTerms: { ...terms, effectiveFrom: '2026-12-01', monthlyAmount: 12_000, recurringDiscount: 0, paymentTermDays: 15 },
    })));
    expect(page).toContain(compact(`Intégrale dès le ${civilLabel('2026-12-01')}`));
    expect(page).toContain(compact(`Nouvelles conditions dès le ${civilLabel('2026-12-01')} Mensualité ${chfAmount(12_000)} Délai de paiement 15 jours`));
  });

  it('les changements qui devaient prendre effet à partir de la résiliation disparaissent du relevé', () => {
    const page = text(render({ ...base, terminationOn: '2026-12-01', nextPeriodStart: null,
      scheduledOffer: { name: 'Intégrale', effectiveAt: '2026-11-30T23:00:00.000Z' },
      scheduledTerms: { ...terms, effectiveFrom: '2026-12-01' },
    }));
    expect(page).toContain('Résiliation confirmée');
    expect(page).not.toContain('Nouvelles conditions');
    expect(page).not.toContain('Intégrale');
  });

  it('une facture au document conservé se télécharge ; sans document, la ligne affiche le badge et désactive le bouton', () => {
    const html = render({ ...base, invoices: [invoice(), invoice({ id: uuid(3), number: '2026-0008', kind: 'PERIOD', periodStart: '2026-12-01', periodEnd: '2026-12-31', hasDocument: false })] });
    expect(html).toContain(`aria-label="Télécharger ${invoiceFileName(invoice())}"`);
    expect(html).toMatch(/<button[^>]*disabled=""[^>]*aria-label="Document de 2026-0008 indisponible"|<button[^>]*aria-label="Document de 2026-0008 indisponible"[^>]*disabled=""/);
    const rows = html.match(/<li><div class="subscription-invoice-row">.*?<\/li>/g) ?? [];
    expect(rows).toHaveLength(2);
    expect(rows[0]).not.toContain('disabled=""');
    expect(rows[0]).not.toContain('PDF indisponible');
    expect(rows[1]).toMatch(/<span[^>]*data-variant="secondary"[^>]*>PDF indisponible<\/span>/);
  });
});

describe('espace abonnement : téléchargement en échec', () => {
  it('chaque échec a un message qui dit quoi faire ; un refus d’accès n’invite pas à réessayer', () => {
    expect(downloadProblem(new RequestFailure('NETWORK_UNAVAILABLE'))).toBe('Le document n’a pas pu être téléchargé. Réessayez.');
    expect(downloadProblem(new RequestFailure('API_UNAVAILABLE', 503))).toBe('Le document n’a pas pu être téléchargé. Réessayez.');
    expect(downloadProblem(new RequestFailure('DOCUMENT_UNAVAILABLE', 409))).toBe('Ce document n’est pas encore disponible.');
    expect(downloadProblem(new RequestFailure('NOT_FOUND', 404))).toBe('Ce document n’est pas disponible avec vos accès.');
    expect(downloadProblem(new RequestFailure('COMMERCIAL_ACCESS_REQUIRED', 403))).toBe('Ce document n’est pas disponible avec vos accès.');
    expect(downloadProblem(new RequestFailure('AUTHENTICATION_REQUIRED', 401))).toBe('Votre connexion a expiré. Reconnectez-vous puis réessayez.');
    expect(downloadProblem(new Error('inattendu'))).toBe('Le document n’a pas pu être téléchargé. Réessayez.');
  });
});

describe('espace abonnement : demandes', () => {
  it('une résiliation envoyée reste « En attente de confirmation », sans fin effective ni nouvelle résiliation possible', () => {
    const html = render({ ...base, requests: [request()] });
    expect(html).toContain('En attente de confirmation');
    expect(html).toContain('Non confirmée');
    expect(html).not.toContain('>Résilier<');
    expect(html).toContain('aria-label="Retirer la demande : Résiliation"');
    expect(html).toContain('Changer d’offre');
  });

  it('une résiliation confirmée montre sa date d’effet acceptée, et ne propose plus ni résiliation ni changement d’offre', () => {
    const confirmed = request({ status: 'ACCEPTED', effectiveOn: '2026-12-31', decidedAt: '2026-11-21T10:00:00.000Z', version: 2, response: 'Fin convenue.' });
    const page = text(render({ ...base, terminationOn: '2026-12-31', requests: [confirmed] }));
    expect(page).toContain('Résiliation confirmée');
    expect(page).toContain(`Fin effective le ${civilLabel('2026-12-31')}`);
    expect(page).toContain('Confirmée');
    expect(page).toContain('Drivy : Fin convenue.');
    expect(page).not.toContain('Changer d’offre');
    expect(page).not.toContain(' Résilier ');
    expect(page).toContain('Régularisation');
  });

  it('une demande refusée rejoint l’historique avec la réponse de Drivy ; une nouvelle demande du même type reste possible', () => {
    const refused = request({ kind: 'OFFER_CHANGE', desiredOn: null, requestedModules: ['COLLECTIVE_COURSES'], status: 'REFUSED', decidedAt: '2026-11-21T10:00:00.000Z',
      version: 2, response: 'Offre inchangée.' });
    const html = render({ ...base, requests: [refused] });
    expect(html).toContain('subscription-history');
    expect(text(html)).toContain('Refusée');
    expect(text(html)).toContain('Drivy : Offre inchangée.');
    expect(html).not.toContain('Retirer la demande');
    expect(html).toContain('>Changer d’offre<');
    // Une demande refusée ne change aucun module : la vue garde Cours collectifs non inclus.
    expect(text(html)).toContain('Cours collectifs non inclus');
  });
});

describe('espace abonnement : accès conservé', () => {
  it('école suspendue : factures, téléchargement, contact et régularisation restent proposés, sans rien qui réactive le service', () => {
    const html = render({ ...base, restriction: { reason: 'SUSPENDED', closes: ['NEW_LESSONS'], causes: ['PAYMENT'] },
      dunning: { suspended: true, causes: ['PAYMENT'], since: '2026-11-20', invoiceNumber: '2026-0007', dueOn: '2026-11-15', balance: 40_000, suspensionOn: null },
      invoices: [invoice({ settlement: { state: 'UNPAID', allocated: 0, credited: 0, balance: 40_000, overdue: true } })] });
    const page = text(html);
    expect(page).toContain('Abonnement suspendu');
    expect(page).toContain('L’historique reste consultable.');
    expect(html).toContain(`aria-label="Télécharger ${invoiceFileName(invoice())}"`);
    expect(html).toContain('Demander une régularisation');
    expect(html).toContain('mailto:contact@example.invalid');
    expect(page).not.toMatch(/Réactiver|Reprendre le service/);
  });

  it('essai terminé : la page reste lisible et propose la régularisation et le contact', () => {
    const page = text(render({ ...base, lifecycle: 'TRIAL_EXPIRED', paidStartsOn: null, restriction: { reason: 'TRIAL_EXPIRED', closes: ['NEW_LESSONS'] },
      trial: { startsAt: '2026-10-01T00:00:00.000Z', endsAt: '2026-11-01T00:00:00.000Z' }, debt: null }));
    expect(page).toContain('Essai terminé');
    expect(page).toContain('Fin de l’essai');
    expect(page).toContain('Demander une régularisation');
    expect(page).toContain('contact@example.invalid');
  });

  it('abonnement résilié : documents et contact restent, seule la régularisation est proposée', () => {
    const html = render({ ...base, lifecycle: 'TERMINATED', terminationOn: '2026-11-15', restriction: { reason: 'TERMINATED', closes: ['NEW_LESSONS'] }, invoices: [invoice()] });
    expect(text(html)).toContain('Abonnement résilié');
    expect(html).toContain(`aria-label="Télécharger ${invoiceFileName(invoice())}"`);
    expect(html).not.toContain('>Changer d’offre<');
    expect(html).not.toContain('>Résilier<');
    expect(html).toContain('>Régularisation<');
  });
});

import { z } from 'zod';

/** Tableau de bord commercial (R01-T10) : la forme relue depuis l'API. Aucun total n'est calculé ici, sauf la somme des lignes affichées. */
const day = z.iso.date();
const cents = z.number().int().min(0);
const count = z.number().int().min(0);

export const dashboardSituations = ['PREPARATION', 'TRIAL', 'TRIAL_EXPIRED', 'ACTIVE', 'SUSPENDED', 'TERMINATED', 'ARCHIVED'] as const;
export type DashboardSituation = (typeof dashboardSituations)[number];
const preparations = ['AWAITING_SCHOOL', 'IN_PREPARATION', 'ACTIVE', 'ARCHIVED'] as const;
const actionKinds = ['SUSPENSION_UPCOMING', 'OVERDUE', 'DELIVERY_FAILED', 'REMINDER_FAILED', 'REQUEST_OPEN', 'TERMS_MISSING', 'OPENING_INCOMPLETE'] as const;

const action = z.object({ kind: z.enum(actionKinds), onDate: day.nullable(), amount: cents.nullable(), count: z.number().int().min(1), codes: z.array(z.string()) });
const client = z.object({
  id: z.uuid(), name: z.string(), situation: z.enum(dashboardSituations), preparation: z.enum(preparations), invoiced: cents, credited: cents, collected: cents,
  regularized: cents, outstanding: cents, overdue: cents, monthly: cents.nullable(), monthlyState: z.enum(['NONE', 'DEFINED', 'FREE', 'MISSING', 'PAUSED']),
  nextRenewalOn: day.nullable(), trialLastDay: day.nullable(), terminationOn: day.nullable(),
  /** Effectifs actifs de l'école rattachée, par rôle ; null sans école rattachée. */
  members: z.object({ instructors: count, learners: count }).nullable(), actions: z.array(action).max(12),
});
const dashboard = z.object({
  today: day, from: day, to: day, horizonOn: day, autoSuspend: z.boolean(),
  totals: z.object({
    clients: count, invoiced: cents, invoiceCount: count, credited: cents, creditCount: count, collected: cents, paymentCount: count, regularized: cents,
    outstanding: cents, overdue: cents, overdueInvoices: count, monthly: cents, monthlyClients: count, monthlyFree: count, monthlyMissing: count, monthlyPaused: count,
    renewalsSoon: count, trialsEndingSoon: count, terminationsUpcoming: count, instructors: count, learners: count, withActions: count,
  }),
  situations: z.record(z.enum(dashboardSituations), count),
  preparations: z.record(z.enum(preparations), count),
  truncated: z.boolean(), clients: z.array(client),
});
export const platformDashboardResult = z.object({ data: dashboard, serverTime: z.iso.datetime() });
export type PlatformDashboard = z.infer<typeof dashboard>;
export type PlatformDashboardClient = z.infer<typeof client>;
export type PlatformDashboardAction = z.infer<typeof action>;

export const situationLabel = (value: DashboardSituation) => ({
  PREPARATION: 'Préparation', TRIAL: 'Essai', TRIAL_EXPIRED: 'Essai terminé', ACTIVE: 'Actives', SUSPENDED: 'Suspendues', TERMINATED: 'Résiliées', ARCHIVED: 'Archivées',
})[value];
export const actionLabel = (item: PlatformDashboardAction) => {
  if (item.kind === 'REQUEST_OPEN') return ({ OFFER_CHANGE: 'Changement d’offre demandé', TERMINATION: 'Résiliation demandée', REGULARIZATION: 'Régularisation demandée' } as Record<string, string>)[item.codes[0] ?? ''] ?? 'Demande à traiter';
  if (item.kind === 'OPENING_INCOMPLETE') return item.codes[0] === 'AWAITING_SCHOOL' ? 'École à ouvrir' : 'Ouverture inachevée';
  return ({ SUSPENSION_UPCOMING: 'Suspension à venir', OVERDUE: item.count > 1 ? `${item.count} factures en retard` : 'Facture en retard',
    DELIVERY_FAILED: item.count > 1 ? `${item.count} envois en échec` : 'Envoi en échec',
    REMINDER_FAILED: item.count > 1 ? `${item.count} relances non remises` : 'Relance non remise', TERMS_MISSING: 'Conditions à compléter' })[item.kind];
};

export type DashboardPreset = 'month' | 'previous' | 'quarter' | 'year';
export const dashboardPresets: { value: DashboardPreset; label: string }[] = [
  { value: 'month', label: 'Ce mois' }, { value: 'previous', label: 'Mois dernier' }, { value: 'quarter', label: '3 mois' }, { value: 'year', label: 'Cette année' },
];
const iso = (year: number, month: number, date: number) => new Date(Date.UTC(year, month, date)).toISOString().slice(0, 10);
/** Bornes d'un raccourci à partir du jour de Zurich ; l'API relit et borne la période. */
export function presetRange(preset: DashboardPreset, now = new Date()) {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Zurich', year: 'numeric', month: '2-digit', day: '2-digit' }).format(now);
  const [year, month] = today.split('-').map(Number) as [number, number, number];
  if (preset === 'previous') return { from: iso(year, month - 2, 1), to: iso(year, month - 1, 0) };
  if (preset === 'quarter') return { from: iso(year, month - 3, 1), to: today };
  if (preset === 'year') return { from: iso(year, 0, 1), to: today };
  return { from: iso(year, month - 1, 1), to: today };
}

/**
 * Détail d'un indicateur : les écoles qui y contribuent et la somme de leurs lignes. Sans autre filtre et sans liste tronquée, cette somme est le total
 * calculé par le serveur ; chaque école ouvre ensuite sa fiche, ses factures et ses règlements.
 */
export type DashboardMetric = 'invoiced' | 'credited' | 'collected' | 'regularized' | 'outstanding' | 'overdue' | 'monthly' | 'terminations' | 'renewals' | 'trials';
type Client = z.infer<typeof client>;
export const metricLabel: Record<DashboardMetric, string> = {
  invoiced: 'Facturé', credited: 'Avoirs', collected: 'Encaissé', regularized: 'Régularisé', outstanding: 'Restant dû', overdue: 'En retard', monthly: 'Revenu mensuel',
  terminations: 'Résiliations prévues', renewals: 'Renouvellements', trials: 'Fins d’essai',
};
const moneyMetrics = new Set<DashboardMetric>(['invoiced', 'credited', 'collected', 'regularized', 'outstanding', 'overdue', 'monthly']);
export const isMoneyMetric = (metric: DashboardMetric) => moneyMetrics.has(metric);
export function contributes(metric: DashboardMetric, item: Client, data: Pick<PlatformDashboard, 'today' | 'horizonOn'>) {
  switch (metric) {
    case 'monthly': return item.monthlyState !== 'NONE';
    case 'terminations': return item.terminationOn !== null && item.terminationOn > data.today && item.situation !== 'TERMINATED';
    case 'renewals': return item.nextRenewalOn !== null && item.nextRenewalOn <= data.horizonOn;
    case 'trials': return item.trialLastDay !== null && item.trialLastDay <= data.horizonOn;
    default: return item[metric] > 0;
  }
}
/** Somme d'un indicateur sur des lignes : un montant pour l'argent (seule une mensualité définie compte), un nombre d'écoles sinon. */
export function metricSum(metric: DashboardMetric, rows: readonly Client[], data: Pick<PlatformDashboard, 'today' | 'horizonOn'>) {
  if (metric === 'monthly') return rows.reduce((sum, item) => sum + (item.monthlyState === 'DEFINED' ? item.monthly ?? 0 : 0), 0);
  if (isMoneyMetric(metric)) return rows.reduce((sum, item) => sum + (item[metric as Exclude<DashboardMetric, 'monthly' | 'terminations' | 'renewals' | 'trials'>]), 0);
  return rows.filter(item => contributes(metric, item, data)).length;
}
/** Total serveur de chaque indicateur, pour vérifier qu'il égale la somme de son détail. */
export const metricTotal = (metric: DashboardMetric, totals: PlatformDashboard['totals']) => ({
  invoiced: totals.invoiced, credited: totals.credited, collected: totals.collected, regularized: totals.regularized, outstanding: totals.outstanding, overdue: totals.overdue,
  monthly: totals.monthly, terminations: totals.terminationsUpcoming, renewals: totals.renewalsSoon, trials: totals.trialsEndingSoon,
})[metric];

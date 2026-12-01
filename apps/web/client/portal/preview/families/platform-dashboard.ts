import { previewId } from '../fixtures';

const dashboardRow = (id: number, name: string, values: Record<string, unknown>) => ({ id: previewId(id), name, situation: 'ACTIVE', preparation: 'ACTIVE',
  invoiced: 0, credited: 0, collected: 0, regularized: 0, outstanding: 0, overdue: 0, monthly: null, monthlyState: 'NONE', nextRenewalOn: null, trialLastDay: null,
  terminationOn: null, members: { instructors: 1, learners: 0 }, actions: [], ...values });
/** Tableau de bord commercial fictif (R01-T10) : une école par situation utile ; chaque total est la somme de ses lignes. */
export const previewDashboard = {
  today: '2026-11-22', from: '2026-11-01', to: '2026-11-22', horizonOn: '2026-12-22', autoSuspend: false,
  totals: { clients: 6, invoiced: 18000, invoiceCount: 1, credited: 0, creditCount: 0, collected: 15000, paymentCount: 2, regularized: 0, outstanding: 36000,
    overdue: 36000, overdueInvoices: 2, monthly: 27000, monthlyClients: 2, monthlyFree: 1, monthlyMissing: 0, monthlyPaused: 1, renewalsSoon: 3, trialsEndingSoon: 1,
    terminationsUpcoming: 1, instructors: 9, learners: 80, withActions: 3 },
  situations: { PREPARATION: 1, TRIAL: 1, TRIAL_EXPIRED: 0, ACTIVE: 3, SUSPENDED: 1, TERMINATED: 0, ARCHIVED: 0 },
  preparations: { AWAITING_SCHOOL: 1, IN_PREPARATION: 0, ACTIVE: 5, ARCHIVED: 0 }, truncated: false,
  clients: [
    dashboardRow(901, 'Auto-école Bel-Air', { situation: 'SUSPENDED', outstanding: 24000, overdue: 24000, monthlyState: 'PAUSED', members: { instructors: 2, learners: 11 },
      actions: [{ kind: 'OVERDUE', onDate: '2026-09-30', amount: 24000, count: 1, codes: [] }] }),
    dashboardRow(900, 'Auto-école Exemple', { invoiced: 18000, collected: 6000, outstanding: 12000, overdue: 12000, monthly: 18000, monthlyState: 'DEFINED',
      nextRenewalOn: '2026-12-01', members: { instructors: 3, learners: 42 }, actions: [{ kind: 'OVERDUE', onDate: '2026-11-10', amount: 12000, count: 1, codes: [] },
        { kind: 'REMINDER_FAILED', onDate: '2026-11-20', amount: null, count: 1, codes: [] }] }),
    dashboardRow(905, 'Nouvelle école', { situation: 'PREPARATION', preparation: 'AWAITING_SCHOOL', members: null,
      actions: [{ kind: 'OPENING_INCOMPLETE', onDate: null, amount: null, count: 1, codes: ['AWAITING_SCHOOL'] }] }),
    dashboardRow(903, 'Auto-école des Pins', { monthly: 0, monthlyState: 'FREE', nextRenewalOn: '2026-12-05', members: { instructors: 1, learners: 6 } }),
    dashboardRow(902, 'Auto-école du Lac', { collected: 9000, monthly: 9000, monthlyState: 'DEFINED', nextRenewalOn: '2026-12-15', terminationOn: '2027-01-31',
      members: { instructors: 2, learners: 18 } }),
    dashboardRow(904, 'Auto-école Rivage', { situation: 'TRIAL', trialLastDay: '2026-12-04', members: { instructors: 1, learners: 3 } }),
  ],
};

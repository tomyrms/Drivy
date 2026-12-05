import { useMemo } from 'react';
import { Search } from 'lucide-react';
import { chf } from '../../platform-model';
import {
  actionLabel, contributes, dashboardPresets, dashboardSituations, isMoneyMetric, metricLabel, metricSum, situationLabel,
  type DashboardMetric, type PlatformDashboard, type PlatformDashboardClient,
} from '../../platform-dashboard-model';
import { Alert, AlertDescription, AlertTitle } from '../../components/ui/alert';
import { Badge } from '../../components/ui/badge';
import { Button } from '../../components/ui/button';
import { Input } from '../../components/ui/input';
import { Skeleton } from '../../components/ui/skeleton';
import type { DashboardFilters, PlatformDashboardState } from './use-platform-dashboard';

const shortDay = (value: string) => new Intl.DateTimeFormat('fr-CH', { dateStyle: 'medium', timeZone: 'UTC' }).format(new Date(`${value}T00:00:00Z`));
const clock = (value: string) => new Intl.DateTimeFormat('fr-CH', { dateStyle: 'short', timeStyle: 'short', timeZone: 'Europe/Zurich' }).format(new Date(value));
const urgent = new Set(['SUSPENSION_UPCOMING', 'OVERDUE', 'DELIVERY_FAILED', 'REMINDER_FAILED']);
const plural = (count: number, one: string, many: string) => `${count} ${count > 1 ? many : one}`;

/** Une mensualité : un montant, une gratuité explicite, une pause, une condition manquante ou rien (essai, préparation). Jamais un zéro par défaut. */
export function monthlyText(client: PlatformDashboardClient) {
  if (client.monthlyState === 'MISSING') return 'À compléter';
  if (client.monthlyState === 'PAUSED') return 'En pause';
  if (client.monthlyState === 'FREE') return 'Offert';
  return client.monthly === null ? '—' : chf(client.monthly);
}
const metricText = (metric: DashboardMetric, value: number) => isMoneyMetric(metric) ? chf(value) : plural(value, 'école', 'écoles');

/** Les quatre chiffres d'une ligne ; l'indicateur choisi prend la place de celui qu'il précise. */
function figures(item: PlatformDashboardClient, metric: DashboardMetric | null): [string, string][] {
  return [
    metric === 'credited' ? ['Avoirs', chf(item.credited)] : ['Facturé', chf(item.invoiced)],
    metric === 'regularized' ? ['Régularisé', chf(item.regularized)] : ['Encaissé', chf(item.collected)],
    metric === 'overdue' ? ['En retard', chf(item.overdue)] : ['Dû', chf(item.outstanding)],
    ['Mensuel', monthlyText(item)],
  ];
}

function Figure({ metric, value, filters, choose }: { metric: DashboardMetric; value: string; filters: DashboardFilters; choose: (metric: DashboardMetric | null) => void }) {
  const pressed = filters.metric === metric;
  return <li><button type="button" aria-pressed={pressed} onClick={() => choose(pressed ? null : metric)}>
    <span>{metricLabel[metric]}</span><strong>{value}</strong>
  </button></li>;
}

function Ledger({ data, filters, choose, toggleActions }: {
  data: PlatformDashboard; filters: DashboardFilters; choose: (metric: DashboardMetric | null) => void; toggleActions: () => void;
}) {
  const { totals } = data;
  const notes = [totals.monthlyFree > 0 ? `${totals.monthlyFree} offert${totals.monthlyFree > 1 ? 's' : ''}` : null,
    totals.monthlyPaused > 0 ? `${totals.monthlyPaused} en pause` : null, totals.monthlyMissing > 0 ? `${totals.monthlyMissing} à compléter` : null].filter(Boolean).join(' · ');
  const figure = (metric: DashboardMetric, value: string) => <Figure metric={metric} value={value} filters={filters} choose={choose} />;
  return <div className="platform-ledger">
    <section aria-label="Sur la période"><h3>{shortDay(data.from)} – {shortDay(data.to)}</h3><ul>
      {figure('invoiced', chf(totals.invoiced))}{figure('credited', chf(totals.credited))}
      {figure('collected', chf(totals.collected))}{figure('regularized', chf(totals.regularized))}
    </ul></section>
    <section aria-label="Aujourd’hui"><h3>Au {shortDay(data.today)}</h3><ul>
      {figure('outstanding', chf(totals.outstanding))}{figure('overdue', chf(totals.overdue))}
      {figure('monthly', chf(totals.monthly))}
      {notes && <li className="platform-ledger-note">{notes}</li>}
      {figure('terminations', String(totals.terminationsUpcoming))}
    </ul></section>
    <section aria-label="Échéances à 30 jours"><h3>D’ici le {shortDay(data.horizonOn)}</h3><ul>
      {figure('renewals', String(totals.renewalsSoon))}{figure('trials', String(totals.trialsEndingSoon))}
      <li><button type="button" aria-pressed={filters.onlyActions} onClick={toggleActions}><span>À traiter</span><strong>{totals.withActions}</strong></button></li>
    </ul></section>
    <section aria-label="Effectifs"><h3>Effectifs</h3><dl>
      <div><dt>Moniteurs</dt><dd>{totals.instructors}</dd></div>
      <div><dt>Élèves</dt><dd>{totals.learners}</dd></div>
    </dl></section>
  </div>;
}

function rowDetails(item: PlatformDashboardClient, metric: DashboardMetric | null) {
  return [
    situationLabel(item.situation),
    item.trialLastDay ? `jusqu’au ${shortDay(item.trialLastDay)}` : null,
    metric === 'renewals' && item.nextRenewalOn ? `renouvellement le ${shortDay(item.nextRenewalOn)}` : null,
    item.members ? `${plural(item.members.instructors, 'moniteur', 'moniteurs')} · ${plural(item.members.learners, 'élève', 'élèves')}` : null,
  ].filter(Boolean).join(' · ');
}

export function DashboardSection({ dashboard, busy, openClient }: { dashboard: PlatformDashboardState; busy: boolean; openClient: (id: string) => void }) {
  const { data, filters, setFilters, range, status } = dashboard;
  const rangeInvalid = !range.from || !range.to || range.from > range.to;
  const rows = useMemo(() => {
    if (!data) return [];
    const needle = filters.query.trim().toLocaleLowerCase('fr');
    return data.clients.filter(item => (!filters.situation || item.situation === filters.situation)
      && (!filters.metric || contributes(filters.metric, item, data))
      && (!filters.onlyActions || item.actions.length > 0) && (!needle || item.name.toLocaleLowerCase('fr').includes(needle)));
  }, [data, filters]);
  const shown = useMemo(() => rows.reduce((sum, item) => ({ invoiced: sum.invoiced + item.invoiced, collected: sum.collected + item.collected, outstanding: sum.outstanding + item.outstanding }),
    { invoiced: 0, collected: 0, outstanding: 0 }), [rows]);
  const filtered = filters.situation !== null || filters.metric !== null || filters.onlyActions || filters.query.trim() !== '';
  const choose = (metric: DashboardMetric | null) => setFilters({ ...filters, metric });

  return <section className="platform-section platform-dashboard" aria-labelledby="platform-dashboard-title" aria-busy={status === 'loading'}>
    <h2 id="platform-dashboard-title">Tableau de bord</h2>
    <div className="platform-dashboard-period">
      <div role="group" aria-label="Période">
        {dashboardPresets.map(item => <Button key={item.value} size="sm" variant={dashboard.preset === item.value ? 'secondary' : 'ghost'} aria-pressed={dashboard.preset === item.value}
          onClick={() => dashboard.choosePreset(item.value)}>{item.label}</Button>)}
      </div>
      <div className="platform-dashboard-dates">
        <Input type="date" aria-label="Début de la période" aria-invalid={rangeInvalid} value={range.from} onChange={event => dashboard.chooseRange({ ...range, from: event.target.value })} />
        <Input type="date" aria-label="Fin de la période" aria-invalid={rangeInvalid} value={range.to} onChange={event => dashboard.chooseRange({ ...range, to: event.target.value })} />
      </div>
      {dashboard.readAt && <span className="platform-count" role="status">{status === 'loading' ? 'Actualisation…' : `Calculé le ${clock(dashboard.readAt)}`}</span>}
    </div>
    {rangeInvalid && <p className="platform-dashboard-error" role="alert">La fin de la période doit suivre son début.</p>}
    {status === 'failed' && <Alert variant="destructive"><AlertTitle>Tableau de bord indisponible</AlertTitle><AlertDescription>Les montants n’ont pas pu être calculés.</AlertDescription>
      <Button variant="outline" className="mt-3" disabled={busy} onClick={() => void dashboard.read()}>Réessayer</Button></Alert>}
    {!data && (status === 'loading' || status === 'idle') && <div className="grid gap-3" role="status" aria-label="Chargement du tableau de bord"><Skeleton className="h-28 w-full" /><Skeleton className="h-48 w-full" /></div>}
    {data && <>
      <Ledger data={data} filters={filters} choose={choose} toggleActions={() => setFilters({ ...filters, onlyActions: !filters.onlyActions })} />
      <div className="platform-dashboard-filters">
        <div role="group" aria-label="Situation">
          <Button size="sm" variant={filters.situation === null ? 'secondary' : 'ghost'} aria-pressed={filters.situation === null} onClick={() => setFilters({ ...filters, situation: null })}>Toutes {data.totals.clients}</Button>
          {dashboardSituations.map(key => <Button key={key} size="sm" variant={filters.situation === key ? 'secondary' : 'ghost'} aria-pressed={filters.situation === key}
            onClick={() => setFilters({ ...filters, situation: key })}>{situationLabel(key)} {data.situations[key]}</Button>)}
        </div>
        <div className="platform-dashboard-search">
          <Search aria-hidden="true" />
          <Input type="search" aria-label="Rechercher une école" placeholder="Rechercher" value={filters.query} onChange={event => setFilters({ ...filters, query: event.target.value })} />
          <Button size="sm" variant={filters.onlyActions ? 'secondary' : 'outline'} aria-pressed={filters.onlyActions} onClick={() => setFilters({ ...filters, onlyActions: !filters.onlyActions })}>À traiter</Button>
        </div>
      </div>
      {filters.metric && <div className="platform-dashboard-metric" role="status">
        <span>{metricLabel[filters.metric]} · {plural(rows.length, 'école', 'écoles')} · {metricText(filters.metric, metricSum(filters.metric, rows, data))}</span>
        <Button size="sm" variant="ghost" onClick={() => choose(null)}>Tout afficher</Button>
      </div>}
      {data.truncated && <p className="platform-dashboard-error" role="alert">Seules les 500 premières écoles sont listées. Les totaux portent sur toutes.</p>}
      {rows.length === 0 ? <p className="platform-count" role="status">{data.totals.clients === 0 ? 'Aucune école.' : 'Aucune école pour ces filtres.'}</p>
        : <ul className="platform-dashboard-list">{rows.map(item => <li key={item.id}>
          <button type="button" disabled={busy} onClick={() => openClient(item.id)}>
            <span className="platform-dashboard-name"><strong>{item.name}</strong><span>{rowDetails(item, filters.metric)}</span></span>
            <span className="platform-dashboard-actions">
              {item.actions.map(action => <Badge key={`${action.kind}:${action.codes.join()}`} variant={urgent.has(action.kind) ? 'destructive' : 'outline'}>
                {actionLabel(action)}{action.onDate ? ` · ${shortDay(action.onDate)}` : ''}</Badge>)}
              {contributes('terminations', item, data) && <Badge variant="outline">Résiliation · {shortDay(item.terminationOn!)}</Badge>}
            </span>
            <span className="platform-dashboard-figures">
              {figures(item, filters.metric).map(([label, value]) => <span key={label}><small>{label}</small>{value}</span>)}
            </span>
          </button>
        </li>)}</ul>}
      {filtered && !filters.metric && rows.length > 0 && <p className="platform-count" role="status">{rows.length} sur {data.clients.length} · facturé {chf(shown.invoiced)} · encaissé {chf(shown.collected)} · dû {chf(shown.outstanding)}</p>}
    </>}
  </section>;
}

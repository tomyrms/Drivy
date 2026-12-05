import { CircleAlert, Loader2, RefreshCw, TriangleAlert } from 'lucide-react';
import type { InvitationLink } from '../../invitation-link';
import { Alert, AlertDescription, AlertTitle } from '../../components/ui/alert';
import { Button, buttonVariants } from '../../components/ui/button';
import { Skeleton } from '../../components/ui/skeleton';
import { logoutNoticeText } from '../../logout-notice';
import { entryPageFromPath, entryRoutes, type EntryPageKind, type EntryRoutes } from './entry-model';
import { useEntrySession } from './use-entry-session';
import { EntryFrame } from './entry-frame';
import { AccountEntryPanel } from './account-entry-panel';
import { SchoolsView } from './schools-view';
import { InvitationView } from './invitation-view';

/**
 * `/app` and `/app/invitation` with the rebuilt presentation (#319): sign-in, code and account creation, linked
 * schools, account without school, received invitation and its uncertain result. The invitation link was already
 * taken out of the address by `main.tsx`; it lives only in `invitationLink`, sent once to the BFF.
 */
export function PortalEntryPage({ invitationLink, page = entryPageFromPath(window.location.pathname), routes = entryRoutes }: {
  invitationLink: InvitationLink; page?: EntryPageKind; routes?: EntryRoutes;
}) {
  const state = useEntrySession({ invitationLink, initialPage: page, routes });
  const busy = state.busy !== null;
  const invitationClosed = state.page === 'invitation' && (state.linkMustReopen || state.linkError);
  const errorAction = state.uncertain ? (state.preview ? null : 'recover') : state.error?.action;
  // The code form opens at once: it grants nothing, and the server alone says (on sending) whether the session is signed in.
  const showAuthPanel = !state.authenticated && (state.page === 'account' || (state.loaded && !invitationClosed));
  const showHeading = state.authenticated || invitationClosed;
  return <EntryFrame home={routes.account} width={state.authenticated ? 'wide' : 'narrow'} busy={!state.loaded}
    account={state.authenticated ? { name: state.personName, preferences: routes.preferences, busy: busy || state.uncertain, onLogout: state.logout } : null}>
    {showHeading && <header className="entry-heading">
      {state.page === 'account' && state.authenticated && <p className="entry-eyebrow">{state.personName}</p>}
      <h1 ref={state.heading} tabIndex={-1}>{state.page === 'invitation' ? 'Rejoindre une école' : 'Vos écoles'}</h1>
    </header>}

    <p className="entry-busy" role="status">{busy && state.loaded && <><Loader2 className="entry-spin" aria-hidden="true" />{state.busy}</>}</p>

    <p className="entry-notice" role="status">{state.loaded && !state.authenticated && state.logoutUnconfirmed ? logoutNoticeText : ''}</p>

    {state.error && <Alert variant="destructive">
      <CircleAlert aria-hidden="true" />
      <AlertTitle>{state.error.message}</AlertTitle>
      {state.uncertain && <AlertDescription>La réponse à votre acceptation n’est pas encore connue. Réessayer conserve la même demande : ne demandez pas de nouvelle invitation pour la remplacer.</AlertDescription>}
      {(errorAction === 'retry' || errorAction === 'recover') && <div className="entry-alert-actions">
        <Button variant="outline" disabled={busy} onClick={() => state.refresh()}><RefreshCw aria-hidden="true" />{errorAction === 'recover' ? 'Retrouver la demande' : 'Réessayer'}</Button>
      </div>}
      {errorAction === 'schools' && state.authenticated && <div className="entry-alert-actions">
        <a className={buttonVariants({ variant: 'outline' })} href={routes.account}>Voir mes écoles</a>
      </div>}
    </Alert>}

    {state.linkMustReopen && <Alert className="entry-warning">
      <TriangleAlert aria-hidden="true" />
      <AlertTitle>Reprendre votre invitation</AlertTitle>
      <AlertDescription>Connectez-vous avec le compte invité, puis reprenez le code ou le lien envoyé par votre école.</AlertDescription>
    </Alert>}

    {invitationClosed && !state.authenticated && state.loaded && <a className={buttonVariants({ size: 'lg' })} href={routes.account}>Se connecter</a>}

    {!state.loaded && state.page === 'invitation' && <div className="entry-loading" role="status" aria-label={state.busy ?? 'Chargement'}>
      <Skeleton className="h-9 w-2/3" /><Skeleton className="h-48 w-full" /><Skeleton className="h-12 w-full" />
    </div>}

    {(state.page === 'account' || showAuthPanel) && <AccountEntryPanel routes={routes} invitation={state.page === 'invitation'} pending={!state.loaded}
      signedIn={state.authenticated} codeOpen={state.enteringCode || !state.loaded}
      onCancel={() => state.loaded ? state.setEnteringCode(false) : state.typedCode.set('')}
      typedCode={state.typedCode} onSignedIn={state.signedIn} />}
    {state.loaded && state.authenticated && state.page === 'invitation' && <InvitationView state={state} routes={routes} />}
    {state.authenticated && state.page === 'account' && <SchoolsView state={state} routes={routes} />}
  </EntryFrame>;
}

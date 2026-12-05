import { CircleAlert, CircleCheck, TriangleAlert } from 'lucide-react';
import { Alert, AlertDescription, AlertTitle } from '../../components/ui/alert';
import { Button } from '../../components/ui/button';
import { Skeleton } from '../../components/ui/skeleton';
import { useConsole, type Loaded, type Outcome, type useCommandRunner } from '../../console/context';

/**
 * Shared read state of a rebuilt page: skeleton while loading, a retry after a failure (and a new sign-in when the session
 * expired), nothing once read. `title` names a failed re-read of data still on screen.
 */
export function ReadFeedback({ loaded, label = 'Chargement', title = 'Lecture impossible' }: { loaded: Pick<Loaded<unknown>, 'status' | 'error' | 'reload' | 'needsLogin'>; label?: string; title?: string }) {
  const context = useConsole();
  if (loaded.status === 'loading') return <div className="grid gap-3" role="status" aria-label={label}><Skeleton className="h-12 w-full" /><Skeleton className="h-12 w-full" /><Skeleton className="h-12 w-full" /></div>;
  if (loaded.status !== 'error') return null;
  return <Alert variant="destructive"><AlertTitle>{title}</AlertTitle><AlertDescription>{loaded.error}</AlertDescription>
    <div className="mt-3 flex flex-wrap gap-2"><Button variant="outline" onClick={loaded.reload}>Réessayer</Button>{loaded.needsLogin && <Button variant="outline" onClick={() => context.login()}>Se reconnecter</Button>}</div></Alert>;
}

type CommandFeedbackProps = { showSuccess?: boolean } & (
  | { runner: ReturnType<typeof useCommandRunner>; outcome?: never; blocked?: never }
  /** A request followed outside a runner (command lane): its outcome and, when one is pending, why the next one waits. */
  | { runner?: never; outcome: Outcome; blocked?: string | null | undefined });

/** Result of the last command and the wait for a request still followed by the store. */
export function CommandFeedback({ showSuccess = true, ...props }: CommandFeedbackProps) {
  const context = useConsole();
  const last = props.runner ? props.runner.outcome : props.outcome;
  const blocked = props.runner ? props.runner.blockedReason : props.blocked;
  const outcome = last && (showSuccess || last.tone !== 'success') ? last : null;
  const OutcomeIcon = outcome?.tone === 'success' ? CircleCheck : outcome?.tone === 'warning' ? TriangleAlert : CircleAlert;
  return <>
    {outcome && <Alert variant={outcome.tone === 'error' ? 'destructive' : outcome.tone}>
      <OutcomeIcon aria-hidden="true" /><AlertTitle>{outcome.title}</AlertTitle><AlertDescription>{outcome.message}</AlertDescription>
      {outcome.needsLogin && <div className="col-start-2 mt-3 flex flex-wrap gap-2"><Button variant="outline" onClick={() => context.login({ reauthenticate: outcome.code === 'REAUTH_REQUIRED' })}>Se reconnecter</Button></div>}</Alert>}
    {blocked && <Alert variant="warning"><TriangleAlert aria-hidden="true" /><AlertTitle>Confirmation en attente</AlertTitle><AlertDescription>{blocked}</AlertDescription></Alert>}
  </>;
}

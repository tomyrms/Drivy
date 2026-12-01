import { useEffect, useState } from 'react';
import { ArrowLeft, ArrowRight, CalendarDays, Check, GraduationCap, Plus, ShieldCheck, UserRound } from 'lucide-react';
import { Button } from '../../components/ui/button';
import { Badge } from '../../components/ui/badge';
import { Input } from '../../components/ui/input';
import { Textarea } from '../../components/ui/textarea';
import { Checkbox } from '../../components/ui/checkbox';
import { Field, FieldContent, FieldDescription, FieldError, FieldGroup, FieldLabel } from '../../components/ui/field';
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '../../components/ui/dialog';
import { Alert, AlertDescription, AlertTitle } from '../../components/ui/alert';
import { assignmentIsOpen, isCivilDate, latestPermit, permitState, trainingTransitions } from '../../command-core';
import { useConsole } from '../../console/context';
import { offeringLabel } from '../../invitation-model';
import type { Training } from '../../school-api';
import { PortalSelect } from '../components/portal-select';
import { civil, dateTime } from './dossier-controller';
import { trainingStatusLabels, type LearnerController } from './learner-controller';
import { isProvisional, markLabels } from './learner-projection';
import { CommandFeedback, ReadFeedback } from '../components/feedback';
import { LearnerPrerequisites } from './learner-information';

const permitLabels = { none: 'Pas encore vérifié', valid: 'Permis vérifié', expired: 'Permis expiré', rejected: 'Permis refusé' };

export function LearnerFormations({ state }: { state: LearnerController }) {
  const context = useConsole();
  const [view, setView] = useState<string | null>(null);
  const [review, setReview] = useState(false);
  const projectedTrainings = state.current ? state.trainingView(state.current.id) : null;
  const trainings = projectedTrainings?.trainings ?? [];
  const training = trainings.find(item => item.id === view && !isProvisional(item.id));
  const createOutcome = state.current ? state.outcomeFor(`training:new:${state.current.id}`) : null;
  // A refused creation or assignment comes back where it was typed.
  useEffect(() => {
    if (state.reopen?.kind === 'training-create') { setView('new'); setReview(true); state.consumeReopen(); }
    else if (state.reopen?.kind === 'assignment-create') setView(state.reopen.trainingId);
  }, [state.reopen]);
  const go = (next: string | null) => context.confirmNavigation ? context.confirmNavigation(() => setView(next)) : setView(next);
  if (view === 'new') return <section className="student-subpage"><Button variant="ghost" onClick={() => go(null)}><ArrowLeft />Formations</Button><header className="student-section-heading"><div><p className="student-eyebrow">Nouveau parcours</p><h2>Ouvrir une formation</h2></div></header><form className="student-editor" onSubmit={event => { event.preventDefault(); if (state.canEdit && state.offeringId && isCivilDate(state.startedOn)) setReview(true); }}><FieldGroup><PortalSelect id="learner-offering" label="Formation" value={state.offeringId || null} onValueChange={value => state.setOfferingId(value ?? '')} options={state.availableOfferings.map(offering => ({ value: offering.id, label: offeringLabel(offering, state.offerings) }))} searchable disabled={!state.canEdit} emptyText="Aucune formation disponible" /><Field><FieldLabel htmlFor="learner-started">Date de début</FieldLabel><Input id="learner-started" type="date" value={state.startedOn} onChange={event => state.setStartedOn(event.target.value)} disabled={!state.canEdit} required /></Field></FieldGroup><footer className="student-form-footer"><Button type="button" variant="ghost" onClick={() => go(null)}>Retour</Button><Button disabled={!state.canEdit || !state.offeringId || !isCivilDate(state.startedOn)} type="submit">Relire<ArrowRight /></Button></footer></form>
    <Dialog open={review} onOpenChange={open => setReview(open)}><DialogContent><DialogHeader><DialogTitle>Ouvrir cette formation ?</DialogTitle><DialogDescription>{state.current?.displayName}</DialogDescription></DialogHeader><dl className="student-facts"><div><dt>Formation</dt><dd>{state.availableOfferings.find(item => item.id === state.offeringId)?.label ?? state.availableOfferings.find(item => item.id === state.offeringId)?.categoryCode}</dd></div><div><dt>Début</dt><dd>{isCivilDate(state.startedOn) ? civil(state.startedOn) : 'Date à corriger'}</dd></div></dl><CommandFeedback outcome={createOutcome} blocked={state.waitingReason} /><DialogFooter><Button variant="outline" onClick={() => setReview(false)}>Retour</Button><Button disabled={!state.canEdit || state.waiting || !state.availableOfferings.some(item => item.id === state.offeringId)} onClick={() => { if (state.openTraining() === 'kept') { setReview(false); setView(null); } }}>Ouvrir la formation</Button></DialogFooter></DialogContent></Dialog>
  </section>;
  if (training) return <TrainingManagement training={training} state={state} back={() => go(null)} />;
  return <section className="student-section"><header className="student-section-heading"><h2>Parcours de formation</h2>{!state.current?.archivedAt && <Button variant="outline" disabled={!state.canEdit || !state.availableOfferings.length} onClick={() => go('new')}><Plus />Ouvrir une formation</Button>}</header><ReadFeedback loaded={state.selectedTrainings} /><div className="student-training-list">{trainings.map(item => {
    const mark = projectedTrainings?.marks.get(item.id), provisional = isProvisional(item.id);
    const content = <><span className="student-training-symbol"><GraduationCap aria-hidden="true" /></span><span><strong>{state.title(item)}</strong><span>{item.startedOn ? `Depuis le ${civil(item.startedOn)}` : 'Date de début non renseignée'}{item.closedOn && ` · Clôturée le ${civil(item.closedOn)}`}</span></span><span className="student-training-status">{mark && <Badge variant="outline">{markLabels[mark]}</Badge>}{provisional ? null : item.status === 'ACTIVE' ? <span>{trainingStatusLabels[item.status]}</span> : <Badge variant="secondary">{trainingStatusLabels[item.status]}</Badge>}</span></>;
    // A formation that exists only as a request has no identifier of the school: it opens nothing and no lesson can use it.
    return provisional ? <div className="student-training-row" key={item.id} data-provisional="true">{content}</div>
      : <button type="button" key={item.id} data-training-id={item.id} onClick={() => setView(item.id)}>{content}<ArrowRight aria-hidden="true" /></button>;
  })}</div>{state.selectedTrainings.status === 'ready' && !trainings.length && <div className="student-empty"><GraduationCap aria-hidden="true" /><h3>Aucune formation enregistrée</h3></div>}</section>;
}

function TrainingManagement({ training, state, back }: { training: Training; state: LearnerController; back: () => void }) {
  const [assignReview, setAssignReview] = useState(false);
  const [showPermitHistory, setShowPermitHistory] = useState(false);
  const data = state.dossier.data?.[training.id];
  const shownAssignments = state.assignmentsOf(training.id);
  const active = shownAssignments.assignments.filter(assignment => assignmentIsOpen(assignment));
  const ended = shownAssignments.assignments.filter(assignment => !assignmentIsOpen(assignment));
  const permit = latestPermit(data?.permits ?? [], state.category(training));
  const trainingMark = state.trainingView(training.learnerId).marks.get(training.id);
  const assignOutcome = state.outcomeFor(`assignment:new:${training.id}`);
  useEffect(() => {
    if (state.reopen?.kind === 'assignment-create' && state.reopen.trainingId === training.id) { setAssignReview(true); state.consumeReopen(); }
  }, [state.reopen]);
  const selectedInstructor = state.instructorFor[training.id] ?? '';
  const available = state.instructors.filter(member => !active.some(assignment => assignment.instructorMembershipId === member.id));
  return <section className="student-subpage"><Button variant="ghost" onClick={back}><ArrowLeft />Formations</Button><header className="student-section-heading"><div><p className="student-eyebrow">Permis {state.category(training)}</p><h2>{state.title(training)}</h2></div><span className="student-training-status"><Badge variant="secondary">{trainingStatusLabels[training.status]}</Badge>{trainingMark && <Badge variant="outline">{markLabels[trainingMark]}</Badge>}</span></header>
    <div className="student-management-grid"><main><section className="student-section"><h3>Moniteurs</h3><ReadFeedback loaded={state.dossier} />{active.length ? active.map(assignment => { const mark = shownAssignments.marks.get(assignment.id); return <div className="student-assignment" key={assignment.id} data-assignment-id={assignment.id}><UserRound aria-hidden="true" /><div><strong>{state.name(assignment.instructorMembershipId)}</strong><span>{shownAssignments.provisional.has(assignment.id) ? 'Demande en cours' : `Depuis le ${dateTime(assignment.validFrom, state.school.timeZone)}`}</span></div>{mark && <Badge variant="outline">{markLabels[mark]}</Badge>}<Button variant="ghost" disabled={!state.canEdit || state.dossier.status !== 'ready' || !!mark || shownAssignments.provisional.has(assignment.id)} onClick={() => state.ask({ kind: 'end', training, assignment })}>Retirer</Button></div>; }) : state.dossier.status === 'ready' && <p className="student-muted">Aucun moniteur affecté.</p>}
      {training.status === 'ACTIVE' && !state.current?.archivedAt && <form className="student-assign-form" onSubmit={event => { event.preventDefault(); if (selectedInstructor) setAssignReview(true); }}><PortalSelect id={`assign-${training.id}`} label="Ajouter un moniteur" searchable value={selectedInstructor || null} onValueChange={value => state.setInstructorFor(values => ({ ...values, [training.id]: value ?? '' }))} options={available.map(member => ({ value: member.id, label: member.displayName }))} disabled={!state.canEdit || state.dossier.status !== 'ready'} /><Button type="submit" variant="outline" disabled={!state.canEdit || !available.some(member => member.id === selectedInstructor) || state.dossier.status !== 'ready'}><Plus />Affecter</Button></form>}
      {ended.length > 0 && <div className="student-assignment-history"><h4>Affectations précédentes</h4>{ended.map(assignment => <p key={assignment.id}><strong>{state.name(assignment.instructorMembershipId)}</strong><span>Jusqu’au {assignment.validUntil ? dateTime(assignment.validUntil, state.school.timeZone) : '—'}</span></p>)}</div>}
    </section><section className="student-section"><div className="student-section-heading"><h3>Permis d’élève</h3>{trainingMark === 'checking' && <Badge variant="outline">{markLabels.checking}</Badge>}{state.canReviewPermit && !state.current?.archivedAt && <Button variant="outline" disabled={!state.canEdit || state.dossier.status !== 'ready'} onClick={() => state.ask({ kind: 'permit', training })}><ShieldCheck />Vérifier le permis</Button>}</div>{data?.permitError ? <Alert variant="destructive"><AlertTitle>Permis non consultable</AlertTitle><AlertDescription>{data.permitError}</AlertDescription></Alert> : <><p className="student-permit-state" data-state={permitState(permit)}><ShieldCheck aria-hidden="true" />{permitLabels[permitState(permit)]}</p>{permit && <dl className="student-facts"><div><dt>Vérification</dt><dd>{dateTime(permit.reviewedAt, state.school.timeZone)}</dd></div><div><dt>Validité</dt><dd>{permit.validUntil ? civil(permit.validUntil) : 'Sans date renseignée'}</dd></div>{permit.reason && <div><dt>Motif</dt><dd>{permit.reason}</dd></div>}</dl>}{!!data?.permits?.length && <Button variant="ghost" onClick={() => setShowPermitHistory(value => !value)}>{showPermitHistory ? 'Masquer l’historique' : 'Historique des vérifications'}</Button>}{showPermitHistory && <ol className="student-permit-history">{[...(data?.permits ?? [])].reverse().map(item => <li key={item.id}><strong>{item.decision === 'APPROVED' ? 'Approuvé' : 'Refusé'} · {item.categoryCode}</strong><span>{dateTime(item.reviewedAt, state.school.timeZone)} · {state.name(item.reviewerMembershipId)}</span>{item.reason && <p>{item.reason}</p>}</li>)}</ol>}</>}</section>
      {state.current && <LearnerPrerequisites learnerId={state.current.id} category={state.category(training)} />}
    </main><aside className="student-management-aside"><section className="student-section"><CalendarDays aria-hidden="true" /><h3>Dates du parcours</h3><dl className="student-facts"><div><dt>Début</dt><dd>{training.startedOn ? civil(training.startedOn) : 'Non renseigné'}</dd></div><div><dt>Clôture</dt><dd>{training.closedOn ? civil(training.closedOn) : '—'}</dd></div></dl></section>{!state.current?.archivedAt && <section className="student-section"><h3>Gestion de la formation</h3><div className="student-transition-actions">{trainingTransitions(training.status).map(transition => <Button key={transition.target} variant="outline" disabled={!state.canEdit || trainingMark === 'changing'} onClick={() => state.ask({ kind: 'transition', training, transition })}>{transition.label}<ArrowRight /></Button>)}</div></section>}</aside></div>
    <Dialog open={assignReview} onOpenChange={open => setAssignReview(open)}><DialogContent><DialogHeader><DialogTitle>Affecter ce moniteur ?</DialogTitle><DialogDescription>{state.current?.displayName} · {state.title(training)}</DialogDescription></DialogHeader><p>{state.name(selectedInstructor)}</p><CommandFeedback outcome={assignOutcome} blocked={state.waitingReason} /><DialogFooter><Button variant="outline" onClick={() => setAssignReview(false)}>Retour</Button><Button disabled={!state.canEdit || state.waiting || !available.some(member => member.id === selectedInstructor)} onClick={() => { if (state.assign(training) === 'kept') setAssignReview(false); }}>Confirmer l’affectation</Button></DialogFooter></DialogContent></Dialog>
  </section>;
}

export function LearnerConfirmation({ state }: { state: LearnerController }) {
  const dialog = state.dialog;
  const title = dialog?.kind === 'transition' ? `${dialog.transition.label} ?` : dialog?.kind === 'end' ? 'Retirer cette affectation ?' : dialog?.kind === 'permit' ? 'Vérifier le permis d’élève' : dialog?.kind === 'archive' ? 'Archiver ce dossier ?' : 'Restaurer ce dossier ?';
  const needsAck = dialog?.kind === 'archive' || dialog?.kind === 'transition' && dialog.transition.danger;
  const needsReason = dialog?.kind === 'transition' || dialog?.kind === 'archive' || dialog?.kind === 'restore';
  const problem = state.permitError ?? state.transitionError ?? state.archiveError;
  return <Dialog open={dialog !== null} onOpenChange={open => { if (!open) state.ask(null); }}><DialogContent><DialogHeader><DialogTitle>{title}</DialogTitle><DialogDescription>{state.current?.displayName}{dialog && 'training' in dialog ? ` · ${state.title(dialog.training)}` : ''}</DialogDescription></DialogHeader>
    {dialog?.kind === 'end' && <p>{state.name(dialog.assignment.instructorMembershipId)} ne sera plus affecté à cette formation.</p>}
    {dialog?.kind === 'permit' && <FieldGroup><PortalSelect id="permit-decision" label="Résultat du contrôle" value={state.permit.decision} onValueChange={value => { if (value === 'APPROVED' || value === 'REJECTED') state.setPermit(permit => ({ ...permit, decision: value })); }} options={[{ value: 'APPROVED', label: 'Permis accepté' }, { value: 'REJECTED', label: 'Permis refusé' }]} /><Field orientation="horizontal"><Checkbox id="permit-original" checked={state.permit.physicalSeen} onCheckedChange={value => state.setPermit(permit => ({ ...permit, physicalSeen: value === true }))} /><FieldContent><FieldLabel htmlFor="permit-original">J’ai vu l’original du permis</FieldLabel></FieldContent></Field><Field><FieldLabel htmlFor="permit-validity">Date de fin de validité</FieldLabel><Input id="permit-validity" type="date" value={state.permit.validUntil} onChange={event => state.setPermit(permit => ({ ...permit, validUntil: event.target.value }))} /><FieldDescription>Facultative si aucune date n’est indiquée sur le permis.</FieldDescription></Field><Field><FieldLabel htmlFor="permit-reason">{state.permit.decision === 'REJECTED' ? 'Motif du refus' : 'Observation (facultative)'}</FieldLabel><Textarea id="permit-reason" value={state.permit.reason} onChange={event => state.setPermit(permit => ({ ...permit, reason: event.target.value }))} maxLength={2000} /></Field></FieldGroup>}
    {needsReason && <FieldGroup><Field><FieldLabel htmlFor="learner-command-reason">Motif</FieldLabel><Textarea id="learner-command-reason" value={state.reason} onChange={event => state.setReason(event.target.value)} maxLength={1000} rows={3} /><FieldDescription>Conservé dans l’historique de l’école.</FieldDescription></Field></FieldGroup>}
    {needsAck && <Field orientation="horizontal"><Checkbox id="learner-ack" checked={state.acknowledged} onCheckedChange={value => state.setAcknowledged(value === true)} /><FieldLabel htmlFor="learner-ack">{dialog?.kind === 'archive' ? 'Le dossier sortira de la liste active. Son historique sera conservé.' : 'La formation sera annulée. Son historique sera conservé.'}</FieldLabel></Field>}
    {problem && <FieldError>{problem}</FieldError>}<CommandFeedback outcome={state.dialogOutcome} blocked={state.waitingReason} /><DialogFooter><Button variant="outline" onClick={() => state.ask(null)}>Retour</Button><Button disabled={!state.canWrite || state.waiting || !!problem || needsAck && !state.acknowledged} onClick={() => { state.confirm(); }}>{dialog?.kind === 'permit' ? 'Enregistrer le contrôle' : 'Confirmer'}<Check /></Button></DialogFooter>
  </DialogContent></Dialog>;
}

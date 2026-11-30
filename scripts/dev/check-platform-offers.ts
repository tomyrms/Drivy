/**
 * Offres et droits aux modules (R01-T03, #455), de bout en bout sur la chaîne réelle : navigateur → BFF → API → PostgreSQL avec RLS.
 * Appelée par la recette d'ouverture d'école une fois l'école active : l'opérateur crée une offre depuis la console, l'attribue à la fiche
 * de l'école (programmée puis immédiate), l'école voit ses droits changer sans rien perdre, un appel forcé hors droits est refusé au serveur,
 * et l'école ne peut pas s'accorder elle-même un module. La recette rend ensuite le périmètre complet pour la suite.
 * Comptes et contenus synthétiques ; seuls des contrôles nommés rejoignent le résultat.
 */
import { randomUUID } from 'node:crypto';
import type { Pool } from 'pg';
import type { Page } from '../../infra/dev/browser.js';

type Reply = { status: number; json: unknown };
type SchoolRights = { state: string; modules: { code: string; entitled: boolean }[]; version: number };

export async function verifyPlatformOffers(options: {
  origin: string; administration: Pool; operatorPage: Page; schoolPage: Page; school: { id: string; name: string };
  assert: (value: unknown, label: string) => void; setStage: (value: string) => void;
}): Promise<void> {
  const { origin, administration, operatorPage: page, schoolPage, school, assert, setStage } = options;
  const step = (detail: string) => setStage(`offres et modules · ${detail}`);
  const count = async (sql: string, params: unknown[] = []) => (await administration.query(sql, params)).rows[0].n as number;
  const offerName = 'Messagerie seule · synthétique';
  // La console masque ses rubriques pendant qu'elle relit la fiche : la base se relit jusqu'à l'état attendu, sans délai fixe.
  const settled = async (read: () => Promise<number>, expected: number) => {
    for (let attempt = 0; attempt < 40; attempt += 1) {
      if (await read() === expected) return true;
      await page.waitForTimeout(250);
    }
    return false;
  };

  // Appel forcé depuis la session de l'école : mêmes en-têtes que l'application, sans passer par son interface.
  const call = (method: 'GET' | 'POST', path: string, body?: Record<string, unknown>) => schoolPage.evaluate(async ({ method, path, body }) => {
    const session = await (await fetch('/app/bff/session', { credentials: 'same-origin' })).json() as { csrfToken: string };
    const headers: Record<string, string> = { Accept: 'application/json', 'X-CSRF-Token': session.csrfToken };
    if (body) { headers['Content-Type'] = 'application/json'; headers['Idempotency-Key'] = String(body.operationId); }
    const response = await fetch(path, { method, credentials: 'same-origin', cache: 'no-store', headers, ...(body ? { body: JSON.stringify(body) } : {}) });
    const text = await response.text();
    let json: unknown = null;
    try { json = JSON.parse(text); } catch { json = null; }
    return { status: response.status, json };
  }, { method, path, body }) as Promise<Reply>;
  const rights = async (): Promise<SchoolRights> => {
    const reply = await call('GET', `/app/bff/schools/${school.id}/entitlements`);
    assert(reply.status === 200, 'L’école relit ses droits');
    const json = reply.json as { data?: SchoolRights } & SchoolRights;
    return json.data ?? json;
  };
  const entitled = (data: SchoolRights, code: string) => data.modules.find(module => module.code === code)?.entitled === true;
  const createCourseType = (title: string) => call('POST', `/app/bff/schools/${school.id}/course-types`,
    { operationId: randomUUID(), title, description: '' });
  const courseTypes = () => count('SELECT count(*)::int AS n FROM drivy.course_type WHERE school_id=$1 AND archived_at IS NULL', [school.id]);

  step('une école sans offre garde tout son périmètre');
  const initial = await rights();
  assert(initial.state === 'NOT_CONFIGURED' && entitled(initial, 'MESSAGING') && entitled(initial, 'COLLECTIVE_COURSES'),
    'Sans offre attribuée, l’école garde la messagerie et les cours collectifs');
  assert(!Object.keys(initial).some(key => ['offer', 'offerName', 'reason', 'adjustments'].includes(key)),
    'L’école lit ses droits sans le nom de l’offre, ni motif, ni ajustement');
  const existing = await createCourseType('Sensibilisation avant l’offre · synthétique');
  assert(existing.status === 201, 'Sans offre, l’école crée un type de cours comme avant');
  const typesBefore = await courseTypes();

  step('création d’une offre depuis la console');
  await page.goto(`${origin}/app/plateforme`);
  await page.getByRole('heading', { name: 'Plateforme', level: 1, exact: true }).waitFor();
  await page.getByRole('tab', { name: 'Offres', exact: true }).click();
  await page.getByRole('button', { name: 'Créer une offre', exact: true }).click();
  const offerDialog = page.getByRole('dialog');
  await offerDialog.getByLabel('Nom de l’offre', { exact: true }).fill(offerName);
  assert(await offerDialog.getByRole('checkbox').count() === 2, 'La console ne propose que les deux modules livrés');
  await offerDialog.getByRole('checkbox', { name: 'Messagerie', exact: true }).click();
  await offerDialog.getByRole('button', { name: 'Enregistrer', exact: true }).click();
  await offerDialog.waitFor({ state: 'hidden' });
  await page.getByRole('list', { name: 'Offres' }).getByText(offerName, { exact: true }).waitFor();
  const offers = (await administration.query('SELECT id, modules, status FROM drivy.platform_offer WHERE name=$1', [offerName])).rows;
  assert(offers.length === 1 && offers[0].status === 'ACTIVE' && (offers[0].modules as string[]).join(',') === 'MESSAGING',
    'L’offre créée depuis la console ne contient que la messagerie');

  step('fiche de l’école : attribution programmée, lisible et annulable');
  await page.getByRole('tab', { name: 'Écoles', exact: true }).click();
  await page.getByLabel('Rechercher une école', { exact: true }).fill('Recette');
  await page.getByRole('button', { name: 'Rechercher', exact: true }).click();
  await page.getByText('1 sur 1 école', { exact: true }).waitFor();
  await page.getByRole('list', { name: 'Écoles clientes' }).getByRole('button').first().click();
  const panel = page.getByRole('group', { name: /^Offre et modules de / });
  await panel.waitFor();
  assert((await panel.innerText()).includes('Non configurée'), 'La fiche montre une école sans offre');
  const assignments = (status: 'ACTIVE' | 'CANCELLED') => count(
    'SELECT count(*)::int AS n FROM drivy.platform_offer_assignment a JOIN drivy.platform_client c ON c.id=a.client_id WHERE c.school_id=$1 AND a.status=$2', [school.id, status]);
  const moduleRow = (label: string) => panel.getByRole('list', { name: 'Modules', exact: true }).getByRole('listitem').filter({ hasText: label });
  const assign = async (when: string | null) => {
    await panel.getByRole('button', { name: 'Attribuer une offre', exact: true }).click();
    const dialog = page.getByRole('dialog');
    await dialog.getByLabel('Offre', { exact: true }).click();
    await page.getByRole('option', { name: offerName, exact: true }).click();
    if (when) await dialog.getByLabel('Date d’effet (facultative)', { exact: true }).fill(when);
    const written = await assignments('ACTIVE');
    await dialog.getByRole('button', { name: 'Voir les conséquences', exact: true }).click();
    const consequences = dialog.getByRole('group', { name: 'Conséquences', exact: true });
    await consequences.waitFor();
    const courses = consequences.getByRole('listitem').filter({ hasText: 'Cours collectifs' });
    assert(await courses.getByText('Retiré', { exact: true }).count() === 1
      && await consequences.getByRole('listitem').filter({ hasText: 'Messagerie' }).getByText('Conservé', { exact: true }).count() === 1,
      'Avant d’écrire, la console annonce les cours collectifs retirés et la messagerie conservée');
    assert(await assignments('ACTIVE') === written, 'Voir les conséquences n’écrit aucune attribution');
    await dialog.getByRole('button', { name: 'Attribuer l’offre', exact: true }).click();
    await dialog.waitFor({ state: 'hidden' });
  };
  const inTwoWeeks = new Date(Date.now() + 14 * 86_400_000);
  const pad = (value: number) => String(value).padStart(2, '0');
  const local = `${inTwoWeeks.getFullYear()}-${pad(inTwoWeeks.getMonth() + 1)}-${pad(inTwoWeeks.getDate())}T09:00`;
  await assign(local);
  const scheduled = panel.getByRole('group', { name: 'Offre programmée', exact: true });
  await scheduled.waitFor();
  const scheduledText = await scheduled.innerText();
  assert(scheduledText.includes(offerName) && /Prévue le \d/.test(scheduledText), 'La fiche montre l’offre programmée et sa date d’effet lisible');
  assert((await panel.innerText()).includes('Non configurée'), 'Avant sa date, l’offre programmée ne change pas l’offre en vigueur');
  const waiting = await rights();
  assert(waiting.state === 'NOT_CONFIGURED' && entitled(waiting, 'COLLECTIVE_COURSES'), 'Avant sa date, l’école garde ses cours collectifs');
  assert((await createCourseType('Premiers secours avant la date · synthétique')).status === 201, 'Une offre programmée ne ferme rien avant sa date');
  await scheduled.getByRole('button', { name: `Annuler l’attribution prévue de ${offerName}`, exact: true }).click();
  const cancelDialog = page.getByRole('dialog');
  await cancelDialog.getByRole('button', { name: 'Annuler l’attribution', exact: true }).click();
  await cancelDialog.waitFor({ state: 'hidden' });
  await panel.waitFor();
  assert(await settled(() => assignments('CANCELLED'), 1) && await assignments('ACTIVE') === 0,
    'L’attribution programmée est annulée en base, sans être effacée');
  assert(await scheduled.count() === 0, 'La fiche ne montre plus d’offre programmée');

  step('attribution immédiate : la date d’effet se lit sur la fiche');
  await assign(null);
  await panel.getByText(/^En vigueur depuis le /).waitFor();
  assert((await panel.innerText()).includes(offerName), 'La fiche montre l’offre en vigueur et sa date d’effet');
  await moduleRow('Cours collectifs').getByText('Non accordé', { exact: true }).waitFor();
  assert(await moduleRow('Messagerie').getByText('Accordé', { exact: true }).count() === 1, 'La fiche montre la messagerie accordée et les cours collectifs non accordés');

  step('le serveur refuse l’usage hors droits, même forcé');
  const restricted = await rights();
  assert(restricted.state !== 'NOT_CONFIGURED' && entitled(restricted, 'MESSAGING') && !entitled(restricted, 'COLLECTIVE_COURSES')
    && restricted.version !== initial.version, 'L’école relit aussitôt ses nouveaux droits, sous une nouvelle version');
  const typesAtOffer = await courseTypes();
  const forced = await createCourseType('Sensibilisation hors offre · synthétique');
  assert(forced.status === 403 && (forced.json as { code?: string } | null)?.code === 'MODULE_NOT_ENTITLED',
    'Un appel forcé hors droits est refusé par le serveur avec la cause commerciale');
  assert(await courseTypes() === typesAtOffer, 'Le refus n’écrit rien');

  step('l’école ne s’accorde pas un module');
  const clientId = (await administration.query('SELECT id FROM drivy.platform_client WHERE school_id=$1', [school.id])).rows[0].id as string;
  const adjustments = () => count('SELECT count(*)::int AS n FROM drivy.platform_module_adjustment WHERE client_id=$1', [clientId]);
  const adjustmentsBefore = await adjustments();
  const selfGrant = await call('POST', `/app/bff/platform/clients/${clientId}/adjustments`,
    { operationId: randomUUID(), version: restricted.version, moduleCode: 'COLLECTIVE_COURSES', effect: 'GRANT', reason: 'Accord demandé par l’école' });
  assert(selfGrant.status === 403, 'Un administrateur de l’école n’ajuste pas ses propres modules');
  assert(await adjustments() === adjustmentsBefore && !entitled(await rights(), 'COLLECTIVE_COURSES'), 'Rien n’est accordé ni écrit');

  step('retrait sans effacement, puis réactivation sans perte');
  assert(await courseTypes() === typesAtOffer && typesAtOffer >= typesBefore, 'Les types de cours créés avant l’offre restent en place');
  await moduleRow('Cours collectifs').getByRole('button', { name: 'Accorder Cours collectifs', exact: true }).click();
  const reasonDialog = page.getByRole('dialog');
  await reasonDialog.getByLabel('Motif', { exact: true }).fill('Recette : périmètre complet rétabli');
  await reasonDialog.getByRole('button', { name: 'Enregistrer l’ajustement', exact: true }).click();
  await reasonDialog.waitFor({ state: 'hidden' });
  await moduleRow('Cours collectifs').getByText('Accordé', { exact: true }).waitFor();
  const restored = await rights();
  assert(entitled(restored, 'MESSAGING') && entitled(restored, 'COLLECTIVE_COURSES') && restored.version !== restricted.version,
    'L’ajustement rend les cours collectifs à l’école, sous une nouvelle version de ses droits');
  assert((await createCourseType('Sensibilisation après réactivation · synthétique')).status === 201 && await courseTypes() === typesAtOffer + 1,
    'Après réactivation, l’école crée de nouveau, et rien de ce qui existait n’a été perdu');
  const journal = (await administration.query(
    "SELECT action, count(*)::int AS n FROM drivy.platform_audit_event WHERE result='SUCCESS' AND action IN ('ASSIGN_OFFER','CANCEL_OFFER_ASSIGNMENT','ADJUST_SCHOOL_MODULE') GROUP BY action")).rows;
  const logged = (action: string) => journal.find(row => row.action === action)?.n as number | undefined;
  assert(logged('ASSIGN_OFFER') === 2 && logged('CANCEL_OFFER_ASSIGNMENT') === 1 && logged('ADJUST_SCHOOL_MODULE') === 1,
    'Chaque attribution, annulation et ajustement de l’équipe est au journal commercial');
  await page.getByRole('button', { name: 'Écoles', exact: true }).click();
  await page.getByRole('list', { name: 'Écoles clientes' }).waitFor();
}

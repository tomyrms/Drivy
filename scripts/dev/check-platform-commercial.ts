/** #456 : contrat commercial depuis les écrans réels, BFF, API et PostgreSQL isolés. Données synthétiques uniquement. */
import { resolve } from 'node:path';
import type { Pool } from 'pg';
import type { Page } from '../../infra/dev/browser.js';

export async function verifyPlatformCommercial(options: {
  origin: string; administration: Pool; operatorPage: Page; schoolPage: Page; schoolId: string; artifactDirectory: string;
  assert: (value: unknown, label: string) => void; setStage: (value: string) => void;
}) {
  const { origin, administration, operatorPage: page, schoolPage, schoolId, artifactDirectory, assert, setStage } = options;
  const step = (name: string) => setStage(`contrat commercial · ${name}`);
  const clientId = (await administration.query('SELECT id FROM drivy.platform_client WHERE school_id=$1', [schoolId])).rows[0].id as string;
  const count = async (table: string) => Number((await administration.query(`SELECT count(*) AS n FROM drivy.${table} WHERE client_id=$1`, [clientId])).rows[0].n);
  const day = (offset = 0) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Zurich', year: 'numeric', month: '2-digit', day: '2-digit' })
    .format(new Date(Date.now() + offset * 86_400_000));
  const open = async () => {
    await page.goto(`${origin}/app/plateforme`);
    await page.getByRole('tab', { name: 'Écoles', exact: true }).click();
    await page.getByLabel('Rechercher une école', { exact: true }).fill('Recette');
    await page.getByRole('button', { name: 'Rechercher', exact: true }).click();
    await page.getByText('1 sur 1 école', { exact: true }).waitFor();
    await page.getByRole('list', { name: 'Écoles clientes' }).getByRole('button').first().click();
    await panel.waitFor();
  };
  const panel = page.getByRole('group', { name: /^Contrat de / });
  const dialog = page.getByRole('dialog');
  const submit = async (name: string) => {
    await dialog.getByRole('button', { name, exact: true }).click();
    await dialog.waitFor({ state: 'hidden' });
    await panel.waitFor();
  };
  const operatorState = (expected: string) => panel.locator(':scope > .platform-summary > strong').filter({ hasText: expected }).waitFor();
  const schoolState = async (expected: string) => {
    await schoolPage.goto(`${origin}/app/gestion/${schoolId}/abonnement`);
    await schoolPage.getByRole('heading', { name: 'Abonnement', exact: true }).waitFor();
    await schoolPage.locator('.subscription-head').getByText(expected, { exact: true }).waitFor();
    await schoolPage.getByText('Aucune facture', { exact: true }).waitFor();
  };

  step('conditions incomplètes puis complètes depuis le formulaire');
  await open();
  await panel.getByRole('button', { name: 'Saisir les conditions', exact: true }).click();
  for (const [label, value] of [['Montant initial (CHF)', '500'], ['Remise initiale (CHF)', '100'], ['Mensualité (CHF)', '99'],
    ['Remise mensuelle (CHF)', '9'], ['Durée de la remise (mois)', '2'], ['Délai de paiement (jours)', '30']]) {
    await dialog.getByLabel(label!, { exact: true }).fill(value!);
  }
  await submit('Enregistrer la version');
  await panel.getByText(/^À compléter :/).waitFor();
  assert(await count('platform_paid_start') === 0 && await count('platform_invoice') === 0, 'Des conditions incomplètes ne créent ni début payant ni facture');
  await panel.getByRole('button', { name: 'Nouvelles conditions', exact: true }).click();
  await dialog.getByLabel('Pendant une suspension', { exact: true }).click();
  await page.getByRole('option', { name: 'Ne pas facturer', exact: true }).click();
  await submit('Enregistrer la version');
  await panel.getByText('Complètes', { exact: true }).waitFor();
  const terms = (await administration.query('SELECT sequence,initial_amount,initial_discount,monthly_amount,recurring_discount,recurring_discount_months,suspension_billing FROM drivy.platform_commercial_terms WHERE client_id=$1 ORDER BY sequence', [clientId])).rows;
  assert(terms.length === 2 && terms[0].suspension_billing === null && terms[1].initial_amount === 50_000 && terms[1].initial_discount === 10_000
    && terms[1].monthly_amount === 9_900 && terms[1].recurring_discount === 900 && terms[1].recurring_discount_months === 2 && terms[1].suspension_billing === 'PAUSE',
  'Le formulaire conserve deux versions et les montants exacts en centimes, avec remise temporaire et suspension explicite');

  step('essai puis fin sans dette, visibles par les deux parties');
  await panel.getByRole('button', { name: 'Accorder un essai', exact: true }).click();
  await dialog.getByLabel('Fin', { exact: true }).fill(`${day(30)}T12:00`);
  await submit('Accorder l’essai');
  await operatorState('Essai');
  await schoolState('Essai');
  const trial = (await administration.query(`SELECT t.starts_at, s.completed_at AS activated_at FROM drivy.platform_trial_change t
    JOIN drivy.platform_client c ON c.id=t.client_id JOIN drivy.school_setup s ON s.school_id=c.school_id WHERE t.client_id=$1 AND t.kind='START'`, [clientId])).rows[0];
  assert(trial.starts_at.getTime() === trial.activated_at.getTime(), 'L’essai reprend exactement l’activation proposée');
  await panel.getByRole('button', { name: 'Terminer l’essai', exact: true }).click();
  await dialog.getByLabel('Motif', { exact: true }).fill('Fin convenue pour la recette');
  await submit('Terminer l’essai');
  await operatorState('Essai terminé');
  await schoolState('Essai terminé');
  assert(await count('platform_paid_start') === 0 && await count('platform_invoice') === 0, 'La fin de l’essai est visible côté école sans abonnement payant ni dette');

  step('prolongation et début payant explicite');
  await panel.getByRole('button', { name: 'Prolonger l’essai', exact: true }).click();
  await dialog.getByLabel('Nouvelle fin', { exact: true }).fill(`${day(40)}T12:00`);
  await dialog.getByLabel('Motif', { exact: true }).fill('Prolongation convenue pour la recette');
  await submit('Prolonger');
  await operatorState('Essai');
  await schoolState('Essai');
  assert(await count('platform_trial_change') === 3, 'La prolongation conserve le début et la fin anticipée dans l’historique');
  await panel.getByRole('button', { name: 'Confirmer le payant', exact: true }).click();
  await dialog.getByLabel('Premier jour payant', { exact: true }).fill(day());
  await submit('Confirmer');
  await operatorState('Payant');
  await schoolState('Abonnement actif');
  assert(await count('platform_paid_start') === 1 && await count('platform_invoice') === 0, 'Le payant est confirmé une fois sans activer le traitement facturant');

  step('remise permanente et nouvelle version à la prochaine période');
  await panel.getByRole('button', { name: 'Nouvelles conditions', exact: true }).click();
  await dialog.getByLabel('Durée de la remise (mois)', { exact: true }).fill('');
  await submit('Enregistrer la version');
  await panel.getByRole('group', { name: 'Conditions prévues', exact: true }).waitFor();
  assert((await administration.query('SELECT recurring_discount_months FROM drivy.platform_commercial_terms WHERE client_id=$1 ORDER BY sequence DESC LIMIT 1', [clientId])).rows[0].recurring_discount_months === null,
    'Une remise permanente est configurable depuis la console');

  step('demande puis confirmation distinctes de résiliation');
  await panel.getByRole('button', { name: 'Enregistrer une demande', exact: true }).click();
  await dialog.getByLabel('Demande', { exact: true }).click();
  await page.getByRole('option', { name: 'Résiliation', exact: true }).click();
  await submit('Enregistrer');
  assert((await administration.query("SELECT status,decided_at,effective_on FROM drivy.platform_commercial_request WHERE client_id=$1 AND kind='TERMINATION'", [clientId])).rows[0].status === 'RECEIVED',
    'Enregistrer la demande ne confirme pas la résiliation');
  await schoolState('Abonnement actif');
  await panel.getByRole('button', { name: 'Traiter la demande : Résiliation', exact: true }).click();
  await dialog.getByLabel('Décision', { exact: true }).click();
  await page.getByRole('option', { name: 'Accepter', exact: true }).click();
  await dialog.getByLabel('Date d’effet', { exact: true }).fill(day(2));
  await dialog.getByLabel('Réponse (facultative)', { exact: true }).fill('Fin convenue à cette date.');
  await submit('Enregistrer la décision');
  await schoolState('Abonnement actif');
  const termination = (await administration.query("SELECT requested_on::text,decided_at,effective_on::text FROM drivy.platform_commercial_request WHERE client_id=$1 AND kind='TERMINATION'", [clientId])).rows[0];
  assert(termination.requested_on === day() && termination.decided_at !== null && termination.effective_on === day(2),
    'La résiliation conserve date de demande, confirmation et effet, et ne ferme rien avant sa date');
  // Une demande décidée rejoint l'historique replié de l'espace école ; la réponse s'y lit une fois ouvert.
  await schoolPage.locator('.subscription-history > summary').click();
  await schoolPage.locator('.subscription-history').getByText('Drivy : Fin convenue à cette date.', { exact: true }).waitFor();

  step('rendu du contrat et de l’espace école, bureau et mobile');
  await page.screenshot({ path: resolve(artifactDirectory, '20-commercial-desktop-synthetic.png'), fullPage: true });
  const originalViewport = schoolPage.viewportSize();
  await schoolPage.setViewportSize({ width: 390, height: 844 });
  assert(await schoolPage.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1), 'L’abonnement reste lisible sans défilement horizontal sur mobile');
  await schoolPage.screenshot({ path: resolve(artifactDirectory, '21-subscription-mobile-synthetic.png'), fullPage: true });
  if (originalViewport) await schoolPage.setViewportSize(originalViewport);
}

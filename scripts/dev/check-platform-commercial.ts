/**
 * #456 : contrat commercial depuis les écrans réels, BFF, API et PostgreSQL isolés. #460 : l'espace abonnement de l'école y est vérifié
 * de bout en bout. #463 : facture initiale et mensualité, Mailpit, règlement et correction, tableau de bord et résiliation.
 * Données synthétiques uniquement.
 */
import { randomUUID } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import type { Pool } from 'pg';
import { z } from 'zod';
import type { Page } from '../../infra/dev/browser.js';
import { chfAmount, civilLabel, instantDayLabel, invoiceFileName } from '../../apps/web/client/subscription-model.js';

const billingContact = 'facture-recette@example.invalid';
const mailIdentifier = z.string().regex(/^[a-zA-Z0-9.-]+$/);
const mailList = z.object({ messages: z.array(z.object({
  ID: mailIdentifier, Subject: z.string(), To: z.array(z.object({ Address: z.string() })),
})) });
const mailDetail = z.object({ Attachments: z.array(z.object({
  PartID: mailIdentifier, ContentType: z.string(), FileName: z.string(),
})) });

export async function verifyPlatformCommercial(options: {
  origin: string; administration: Pool; operatorPage: Page; schoolPage: Page; schoolId: string; artifactDirectory: string;
  mailOrigin: string; deliverInvoice: () => Promise<boolean>;
  assert: (value: unknown, label: string) => void; setStage: (value: string) => void;
}) {
  const { origin, administration, operatorPage: page, schoolPage, schoolId, artifactDirectory, mailOrigin, deliverInvoice, assert, setStage } = options;
  const step = (name: string) => setStage(`contrat commercial · ${name}`);
  const clientId = (await administration.query('SELECT id FROM drivy.platform_client WHERE school_id=$1', [schoolId])).rows[0].id as string;
  const count = async (table: string) => Number((await administration.query(`SELECT count(*) AS n FROM drivy.${table} WHERE client_id=$1`, [clientId])).rows[0].n);
  const day = (offset = 0) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Zurich', year: 'numeric', month: '2-digit', day: '2-digit' })
    .format(new Date(Date.now() + offset * 86_400_000));
  const open = async () => {
    await page.goto(`${origin}/app/plateforme`);
    // Comme la recette de l'annuaire : la console démarrée et la liste lue avant la recherche. Sinon la saisie peut précéder
    // le chargement de la liste et se perdre (échecs intermittents de cette étape, sur master aussi).
    await page.getByRole('heading', { name: 'Plateforme', level: 1, exact: true }).waitFor();
    await page.getByRole('tab', { name: 'Écoles', exact: true }).click();
    await page.getByRole('list', { name: 'Écoles clientes' }).waitFor();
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
  const fact = (label: string) => schoolPage.locator('.subscription-statement > div').filter({ has: schoolPage.getByText(label, { exact: true }) }).locator('dd');
  let invoiced = false;
  const schoolState = async (expected: string) => {
    await schoolPage.goto(`${origin}/app/gestion/${schoolId}/abonnement`);
    await schoolPage.getByRole('heading', { name: 'Abonnement', exact: true }).waitFor();
    await schoolPage.locator('.subscription-head').getByText(expected, { exact: true }).waitFor();
    if (!invoiced) await schoolPage.getByText('Aucune facture', { exact: true }).waitFor();
  };
  /** Commandes de facturation de l'opérateur par son BFF, sous sa session et son jeton anti-CSRF : mêmes routes que la console. */
  const operator = async (path: string, body?: Record<string, unknown>) => {
    const request = page.context().request;
    if (!body) {
      const read = await request.get(`${origin}/app/bff/${path}`);
      assert(read.ok(), `Lecture opérateur ${path.replace(/[0-9a-f-]{36}/g, ':id')} acceptée`);
      return (await read.json()).data;
    }
    const session = await (await request.get(`${origin}/app/bff/session`)).json() as { csrfToken: string };
    const written = await request.post(`${origin}/app/bff/${path}`, { headers: { Origin: origin, 'X-CSRF-Token': session.csrfToken }, data: { operationId: randomUUID(), ...body } });
    if (!written.ok()) {
      // Seul le code du problème est rapporté : il ne porte ni identité, ni montant, ni secret.
      const problem = await written.json().catch(() => null) as { code?: unknown } | null;
      setStage(`commande opérateur ${path.replace(/[0-9a-f-]{36}/g, ':id')} refusée (${written.status()} ${typeof problem?.code === 'string' ? problem.code : 'sans code'})`);
      throw new Error('OPERATOR_COMMAND_REFUSED');
    }
    return (await written.json()).data;
  };
  const compact = (value: string | null) => (value ?? '').replace(/\s+/g, '');
  const requests = (kind: string) => administration.query('SELECT status,source FROM drivy.platform_commercial_request WHERE client_id=$1 AND kind=$2', [clientId, kind]).then(result => result.rows);
  const rights = async () => [await count('platform_offer_assignment'), await count('platform_module_adjustment')].join('/');
  const billingPath = `platform/clients/${clientId}`;
  const dashboardRow = page.locator('.platform-dashboard-list > li').filter({ hasText: 'Auto-école Recette' });
  const dashboard = async (invoicedAmount: number, collected: number, outstanding: number) => {
    await page.goto(`${origin}/app/plateforme`);
    await page.getByRole('tab', { name: 'Tableau de bord', exact: true }).waitFor();
    await dashboardRow.waitFor();
    for (const [label, amount] of [['Facturé', invoicedAmount], ['Encaissé', collected], ['Dû', outstanding], ['Mensuel', 9_000]] as const) {
      const figure = dashboardRow.locator('.platform-dashboard-figures > span').filter({ has: page.getByText(label, { exact: true }) });
      assert(compact(await figure.textContent()) === compact(`${label}${chfAmount(amount)}`), `Le tableau de bord affiche « ${label} » d’après les écritures (${amount} centimes)`);
    }
  };
  const mailAttachment = async (subject: string, filename: string) => {
    const mail = (path: string) => fetch(`${mailOrigin}/api/v1/${path}`, { signal: AbortSignal.timeout(5_000), redirect: 'error' });
    const matches = async () => {
      const result = await mail('messages?limit=100');
      if (!result.ok) throw new Error('MAILPIT_LIST_UNAVAILABLE');
      return mailList.parse(await result.json()).messages.filter(message =>
        message.Subject === subject && message.To.some(recipient => recipient.Address === billingContact));
    };
    const before = new Set((await matches()).map(message => message.ID));
    assert(await deliverInvoice() && !await deliverInvoice(), 'Le service d’envoi traite la facture une seule fois sur une reprise');
    const received = (await matches()).filter(message => !before.has(message.ID));
    assert(received.length === 1, 'Mailpit reçoit un seul courriel pour cette facture et ce contact synthétique');
    const details = await mail(`message/${received[0]!.ID}`);
    if (!details.ok) throw new Error('MAILPIT_MESSAGE_UNAVAILABLE');
    const { Attachments: attachments } = mailDetail.parse(await details.json());
    const attachment = attachments[0];
    if (attachments.length !== 1 || attachment?.FileName !== filename || attachment.ContentType !== 'application/pdf') {
      throw new Error('MAILPIT_ATTACHMENT_MISMATCH');
    }
    const payload = await mail(`message/${received[0]!.ID}/part/${attachment.PartID}`);
    if (!payload.ok) throw new Error('MAILPIT_ATTACHMENT_UNAVAILABLE');
    return Buffer.from(await payload.arrayBuffer());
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
  const trial = (await administration.query(`SELECT t.starts_at, t.ends_at, s.completed_at AS activated_at FROM drivy.platform_trial_change t
    JOIN drivy.platform_client c ON c.id=t.client_id JOIN drivy.school_setup s ON s.school_id=c.school_id WHERE t.client_id=$1 AND t.kind='START'`, [clientId])).rows[0];
  assert(trial.starts_at.getTime() === trial.activated_at.getTime(), 'L’essai reprend exactement l’activation proposée');
  assert(compact(await fact('Fin de l’essai').textContent()) === compact(instantDayLabel(trial.ends_at.toISOString())), 'L’école lit la date de fin d’essai du contrat');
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
  const scheduled = (await administration.query('SELECT effective_from::text, recurring_discount_months FROM drivy.platform_commercial_terms WHERE client_id=$1 ORDER BY sequence DESC LIMIT 1', [clientId])).rows[0];
  assert(scheduled.recurring_discount_months === null,
    'Une remise permanente est configurable depuis la console');

  step('facture émise par l’opérateur, retrouvée et téléchargée par l’école');
  const fiche = await operator(`platform/clients/${clientId}`);
  // Une fiche ouverte par un code n'a pas encore de nom de facturation : l'émission l'exige avec l'adresse complète.
  await operator(`platform/clients/${clientId}/update`, { version: fiche.version, ...(fiche.displayName ? {} : { displayName: 'Auto-école Recette' }),
    contactEmail: billingContact, billingStreet: 'Rue de la Recette 1', billingPostalCode: '1200', billingCity: 'Genève', billingCountry: 'CH' });
  const issuerSettings = await operator('platform/billing/issuer');
  await operator('platform/billing/issuer', { version: issuerSettings.version, legalName: 'Drivy Recette Sàrl', street: 'Rue de l’Exemple', buildingNumber: '1', accountHolder: null,
    postalCode: '1000', city: 'Lausanne', country: 'CH', email: 'facturation@example.invalid', iban: 'CH9300762011623852957', taxMode: 'NONE', vatNumber: null,
    taxRateBp: null, pricesIncludeTax: null, taxNote: 'TVA non applicable' });
  let billing = await operator(`platform/clients/${clientId}/billing`);
  billing = await operator(`platform/clients/${clientId}/invoices`, { version: billing.version, kind: 'INITIAL' });
  const draftId = (billing.invoices as { id: string; status: string }[]).find(item => item.status === 'DRAFT')?.id;
  if (!draftId) throw new Error('INITIAL_DRAFT_MISSING');
  billing = await operator(`platform/clients/${clientId}/invoices/${draftId}/issue`, { version: billing.version, confirm: true });
  await operator(`platform/clients/${clientId}/invoices/${draftId}/document`, { version: billing.version });
  const issued = (await administration.query('SELECT number,total,kind,due_on::text AS due_on FROM drivy.platform_invoice WHERE id=$1', [draftId])).rows[0] as { number: string; total: number; kind: 'INITIAL'; due_on: string };
  assert(issued.number && issued.total === 40_000, 'La facture initiale émise porte le montant initial moins sa remise');
  invoiced = true;
  await schoolState('Abonnement actif');
  const invoiceRow = schoolPage.locator('.subscription-invoices > li').filter({ hasText: issued.number });
  await invoiceRow.waitFor();
  assert(compact(await invoiceRow.locator('.subscription-invoice-amount strong').textContent()) === compact(chfAmount(issued.total))
    && compact(await fact('Solde dû').textContent()) === compact(chfAmount(issued.total))
    && compact(await fact('Prochaine échéance').textContent()) === compact(civilLabel(issued.due_on))
    && compact(await fact('Montant initial').textContent()).startsWith(compact(chfAmount(40_000))),
  'L’école lit la facture, le solde dû et l’échéance tels qu’émis');
  assert(compact(await fact('Mensualité').textContent()) === compact(`${chfAmount(9_900)} ${chfAmount(9_000)} sur les 2 premières périodes`),
    'La mensualité contractuelle et le tarif des deux premières périodes sont lisibles séparément');
  await schoolPage.getByText(`Nouvelles conditions dès le ${civilLabel(scheduled.effective_from)}`, { exact: true }).waitFor();
  const futureMonthly = schoolPage.locator('.subscription-side .subscription-details > div')
    .filter({ has: schoolPage.getByText('Mensualité', { exact: true }) }).locator('dd');
  assert(compact(await futureMonthly.textContent()).startsWith(compact(chfAmount(9_000))),
    'L’école lit le tarif programmé et sa date d’effet');
  // Un échec du relais ne produit aucun fichier : le message reste sur la ligne, et le même bouton réessaie.
  const download = schoolPage.getByRole('button', { name: `Télécharger ${invoiceFileName(issued)}`, exact: true });
  await schoolPage.route('**/subscription/invoices/*/document', route => route.fulfill({ status: 503, contentType: 'application/problem+json',
    body: JSON.stringify({ status: 503, code: 'API_UNAVAILABLE', title: 'Service indisponible' }) }), { times: 1 });
  await download.click();
  await invoiceRow.getByRole('alert').filter({ hasText: 'Le document n’a pas pu être téléchargé. Réessayez.' }).waitFor();
  const [file] = await Promise.all([schoolPage.waitForEvent('download'), download.click()]);
  const bytes = await readFile(await file.path());
  assert(file.suggestedFilename() === invoiceFileName(issued) && bytes.subarray(0, 5).toString('latin1') === '%PDF-'
    && await invoiceRow.getByRole('alert').count() === 0, 'Après un échec, le même bouton télécharge le PDF conservé de la facture');
  await schoolPage.screenshot({ path: resolve(artifactDirectory, '22-subscription-desktop-synthetic.png'), fullPage: true });

  step('mensualité remisée, deuxième document et véritable envoi SMTP sur Mailpit');
  billing = await operator(`${billingPath}/billing`);
  billing = await operator(`${billingPath}/invoices`, { version: billing.version, kind: 'PERIOD', periodStart: day() });
  const monthlyDraft = (billing.invoices as { id: string; status: string }[]).find(item => item.status === 'DRAFT');
  if (!monthlyDraft) throw new Error('MONTHLY_DRAFT_MISSING');
  const monthlyId = monthlyDraft.id;
  billing = await operator(`${billingPath}/invoices/${monthlyId}/issue`, { version: billing.version, confirm: true });
  await operator(`${billingPath}/invoices/${monthlyId}/document`, { version: billing.version });
  const monthly = (await administration.query<{ number: string; total: number; due_on: string }>(
    "SELECT number,total,due_on::text FROM drivy.platform_invoice WHERE id=$1 AND kind='PERIOD'", [monthlyId],
  )).rows[0]!;
  assert(monthly.total === 9_000 && monthly.number !== issued.number, 'La première mensualité applique sa remise et reçoit un numéro distinct');
  await schoolState('Abonnement actif');
  const monthlyDownload = schoolPage.getByRole('button', { name: `Télécharger ${invoiceFileName({ ...monthly, kind: 'PERIOD' })}`, exact: true });
  const [monthlyFile] = await Promise.all([schoolPage.waitForEvent('download'), monthlyDownload.click()]);
  const monthlyBytes = await readFile(await monthlyFile.path());
  assert(monthlyBytes.subarray(0, 5).toString('latin1') === '%PDF-', 'L’école télécharge aussi la mensualité au format PDF');
  if (process.env.DRIVY_E2E_LOCAL_PDF === '1' && !process.env.CI) {
    const directory = resolve(artifactDirectory, '../r01-local');
    await mkdir(directory, { recursive: true });
    await writeFile(resolve(directory, 'initial-synthetic.pdf'), bytes);
    await writeFile(resolve(directory, 'monthly-synthetic.pdf'), monthlyBytes);
  }
  const deliveryPath = `${billingPath}/invoices/${draftId}/delivery`;
  const preview = await operator(`${deliveryPath}/preview`);
  assert(preview.ready && preview.to === billingContact && preview.paymentMode === 'QR', 'L’aperçu signé de l’envoi vise le contact synthétique et le PDF avec QR');
  billing = await operator(`${billingPath}/billing`);
  await operator(deliveryPath, { version: billing.version, confirm: true, resend: false, previewToken: preview.previewToken });
  assert(bytes.equals(await mailAttachment(preview.subject, preview.fileName)), 'Le PDF reçu par SMTP est identique octet pour octet à celui téléchargé par l’école');
  billing = await operator(`${billingPath}/billing`);
  const initialAfterMail = (billing.invoices as { id: string; balance: number; dueOn: string; delivery: { status: string } | null }[])
    .find(invoice => invoice.id === draftId);
  assert(initialAfterMail?.delivery?.status === 'ACCEPTED' && initialAfterMail?.balance === 40_000
    && initialAfterMail?.dueOn === issued.due_on && await count('platform_payment') === 0,
  'L’acceptation SMTP est enregistrée, avec échéance et solde inchangés et aucun règlement');

  step('règlement partiel, solde puis correction visibles par les deux parties');
  const payment = { currency: 'CHF', receivedOn: day(), method: 'BANK_TRANSFER', reference: null, note: null };
  const pay = async (amount: number, allocations: { invoiceId: string; amount: number }[]) => {
    const current = await operator(`${billingPath}/billing`);
    return operator(`${billingPath}/payments`, { ...payment, version: current.version, amount, allocations, spread: false, confirmDuplicate: false });
  };
  const reconcile = async (collected: number, outstanding: number) => {
    await schoolState('Abonnement actif');
    assert(compact(await fact('Solde dû').textContent()) === compact(chfAmount(outstanding)),
      `L’abonnement affiche le solde des écritures (${outstanding} centimes)`);
    await dashboard(49_000, collected, outstanding);
  };
  await pay(10_000, [{ invoiceId: draftId, amount: 10_000 }]);
  await reconcile(10_000, 39_000);
  billing = await pay(39_000, [{ invoiceId: draftId, amount: 30_000 }, { invoiceId: monthlyId, amount: 9_000 }]);
  await reconcile(49_000, 0);
  const finalPayment = (billing.payments as { id: string; amount: number }[]).find(item => item.amount === 39_000);
  if (!finalPayment) throw new Error('PAYMENT_TO_CORRECT_MISSING');
  billing = await operator(`${billingPath}/payments/${finalPayment.id}/correct`, {
    ...payment, version: billing.version, amount: 38_000, reason: 'Montant relu pour la recette',
  });
  const writtenPayments = billing.payments as { id: string; amount: number; status: string; correctsPaymentId: string | null }[];
  assert(writtenPayments.some(item => item.id === finalPayment.id && item.status === 'VOIDED')
    && writtenPayments.some(item => item.correctsPaymentId === finalPayment.id && item.amount === 38_000 && item.status === 'RECORDED'),
  'La correction conserve l’original et le lien vers le règlement rectifié');
  await reconcile(48_000, 1_000);
  await page.screenshot({ path: resolve(artifactDirectory, '23-dashboard-desktop-synthetic.png'), fullPage: true });
  const desktopViewport = page.viewportSize();
  await page.setViewportSize({ width: 390, height: 844 });
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1),
    'Le tableau de bord opérateur est utilisable sans défilement horizontal à 390 px');
  await page.screenshot({ path: resolve(artifactDirectory, '24-dashboard-mobile-synthetic.png'), fullPage: true });
  if (desktopViewport) await page.setViewportSize(desktopViewport);

  step('demande de changement d’offre de l’école, sans effet avant décision, puis refusée');
  const rightsBefore = await rights();
  await schoolPage.getByRole('button', { name: 'Changer d’offre', exact: true }).click();
  await schoolPage.getByRole('dialog').getByText('Cours collectifs', { exact: true }).click();
  await schoolPage.getByRole('dialog').getByRole('button', { name: 'Envoyer la demande', exact: true }).click();
  await schoolPage.getByRole('dialog').waitFor({ state: 'hidden' });
  await schoolPage.getByText('Demande reçue par Drivy.', { exact: true }).waitFor();
  assert(JSON.stringify(await requests('OFFER_CHANGE')) === JSON.stringify([{ status: 'RECEIVED', source: 'SCHOOL' }]) && await rights() === rightsBefore,
    'La demande de l’école est reçue une fois, sans attribution d’offre ni ajustement de modules');
  await open();
  await panel.getByRole('button', { name: 'Traiter la demande : Changement d’offre', exact: true }).click();
  await dialog.getByLabel('Décision', { exact: true }).click();
  await page.getByRole('option', { name: 'Refuser', exact: true }).click();
  await dialog.getByLabel('Réponse', { exact: true }).fill('Offre inchangée pour la recette.');
  await submit('Enregistrer la décision');
  await schoolState('Abonnement actif');
  await schoolPage.locator('.subscription-history > summary').click();
  const refusedItem = schoolPage.locator('.subscription-history .subscription-requests > li').filter({ hasText: 'Changement d’offre' });
  await refusedItem.getByText('Drivy : Offre inchangée pour la recette.', { exact: true }).waitFor();
  assert(await refusedItem.getByText('Refusée', { exact: true }).count() === 1 && await rights() === rightsBefore,
    'Le refus et sa réponse sont lus par l’école ; ses droits restent ceux d’avant la demande');

  step('réponse perdue, reprise par le reçu, puis retrait par l’école');
  // La demande arrive à l'API mais sa réponse ne revient pas au navigateur : seul le reçu peut établir le résultat.
  await schoolPage.route('**/subscription/requests', async route => {
    if (route.request().method() !== 'POST') return route.continue();
    await route.fetch();
    return route.abort('failed');
  }, { times: 1 });
  await schoolPage.getByRole('button', { name: 'Régularisation', exact: true }).click();
  await schoolPage.getByRole('dialog').getByLabel('Message', { exact: true }).fill('Question de recette sur le solde.');
  await schoolPage.getByRole('dialog').getByRole('button', { name: 'Envoyer la demande', exact: true }).click();
  const verify = schoolPage.getByRole('button', { name: 'Vérifier le résultat', exact: true });
  await verify.waitFor();
  assert(JSON.stringify(await requests('REGULARIZATION')) === JSON.stringify([{ status: 'RECEIVED', source: 'SCHOOL' }]),
    'La demande à la réponse perdue est enregistrée une seule fois par l’API');
  await verify.click();
  await schoolPage.getByText('Le résultat de la demande est confirmé.', { exact: true }).waitFor();
  const regularization = schoolPage.locator('.subscription-requests > li').filter({ hasText: 'Question de recette sur le solde.' });
  await regularization.getByText('Reçue', { exact: true }).waitFor();
  assert((await requests('REGULARIZATION')).length === 1, 'Le reçu confirme la demande sans la renvoyer');
  await schoolPage.getByRole('button', { name: 'Retirer la demande : Régularisation', exact: true }).click();
  await schoolPage.getByRole('dialog').getByRole('button', { name: 'Retirer', exact: true }).click();
  await schoolPage.getByText('La demande est retirée.', { exact: true }).waitFor();
  assert(JSON.stringify(await requests('REGULARIZATION')) === JSON.stringify([{ status: 'WITHDRAWN', source: 'SCHOOL' }]),
    'L’école retire sa demande tant que Drivy ne l’a pas décidée');

  step('demande puis confirmation distinctes de résiliation');
  await schoolPage.getByRole('button', { name: 'Résilier', exact: true }).click();
  const terminationForm = schoolPage.getByRole('dialog');
  await terminationForm.getByLabel('Date souhaitée', { exact: true }).fill(day(2));
  await terminationForm.getByRole('button', { name: 'Envoyer la demande', exact: true }).click();
  await schoolPage.getByText('Demande reçue. Elle reste en attente de confirmation par Drivy.', { exact: true }).waitFor();
  const requestedTermination = (await administration.query(
    "SELECT source,status,decided_at,effective_on FROM drivy.platform_commercial_request WHERE client_id=$1 AND kind='TERMINATION'", [clientId],
  )).rows[0];
  assert(requestedTermination.source === 'SCHOOL' && requestedTermination.status === 'RECEIVED'
    && requestedTermination.decided_at === null && requestedTermination.effective_on === null,
  'La demande du responsable crée une résiliation en attente sans arrêter l’abonnement');
  await schoolState('Abonnement actif');
  const pendingTermination = schoolPage.locator('.subscription-requests > li').filter({ hasText: 'Résiliation' })
    .getByText('En attente de confirmation', { exact: true });
  await pendingTermination.waitFor();
  assert(await pendingTermination.count() === 1, 'L’école voit sa résiliation « En attente de confirmation » tant que Drivy ne l’a pas confirmée');
  await open();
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
  const confirmed = schoolPage.locator('.subscription-history .subscription-requests > li').filter({ hasText: 'Drivy : Fin convenue à cette date.' });
  await confirmed.getByText('Confirmée', { exact: true }).waitFor();
  assert(compact(await confirmed.textContent()).includes(compact(civilLabel(day(2)))),
    'L’école lit la résiliation confirmée et la date d’effet acceptée');
  assert(await schoolPage.getByText(`Nouvelles conditions dès le ${civilLabel(scheduled.effective_from)}`, { exact: true }).count() === 0,
    'Les conditions prévues après la fin du service ne sont plus annoncées');
  billing = await operator(`${billingPath}/billing`);
  assert(billing.terminationOn === day(2) && billing.periods.length === 1 && billing.periods[0].startsOn === day(),
    'L’échéancier s’arrête à la date d’effet et conserve la période déjà engagée');
  const [retainedFile] = await Promise.all([schoolPage.waitForEvent('download'), download.click()]);
  assert(bytes.equals(await readFile(await retainedFile.path())), 'La résiliation confirmée conserve l’accès au document de la facture initiale');

  step('rendu du contrat et de l’espace école, bureau et mobile');
  await page.screenshot({ path: resolve(artifactDirectory, '20-commercial-desktop-synthetic.png'), fullPage: true });
  const originalViewport = schoolPage.viewportSize();
  await schoolPage.setViewportSize({ width: 390, height: 844 });
  assert(await schoolPage.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1), 'L’abonnement reste lisible sans défilement horizontal sur mobile');
  await schoolPage.screenshot({ path: resolve(artifactDirectory, '21-subscription-mobile-synthetic.png'), fullPage: true });
  if (originalViewport) await schoolPage.setViewportSize(originalViewport);
}

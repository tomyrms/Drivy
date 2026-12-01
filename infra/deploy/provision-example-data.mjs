#!/usr/bin/env node
/**
 * Données fictives additives de « Luc auto école », pour les essais demandés par le porteur. CT114 uniquement.
 * Usage root : node provision-example-data.mjs --apply --school-state /root/drivy-refonte-provision-luc.json
 *
 * Préalable : provision-school.mjs a créé l'école et son administrateur `luc`, et l'administrateur l'a activée
 * (textes adoptés puis activation, depuis le web ou l'API). Ordre complet : docs/implementation/donnees-fictives-remise-a-zero.md.
 *
 * 1. Comptes fournisseur `moniteur@example.com` (Alex Martin) et `eleve@example.com` (Léa Morel) : l'e-mail est
 *    l'identifiant exigé par le realm ; marqués par l'opération ; mot de passe aléatoire non temporaire.
 *    État de reprise et accès dans /root/drivy-example-accounts.json, root 0600.
 * 2. Une transaction : moniteur, prestation B désactivée, six élèves « · exemple » (identité sur drivy.person,
 *    migration 041), formations et affectations. Une seconde exécution avec le même état ne crée rien.
 *
 * Ni mot de passe, ni jeton, ni erreur SQL sur stdout/stderr. Les réglages existants de l'école ne sont jamais remplacés.
 */
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { realpathSync } from 'node:fs';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseEnv } from 'node:util';
import { atomicPrivate, issuer, keycloakAdmin, marker, readPrivate, validateDatabaseURL } from './provision-school.mjs';

const adminBase = 'http://127.0.0.1:8081/identity';
const vaultPath = '/root/drivy-example-accounts.json';
const databaseName = 'drivy_refonte';
const ownerName = 'drivy_refonte_owner';
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const require = createRequire(new URL('../../apps/api/package.json', import.meta.url));
const tables = ['person', 'identity_link', 'school', 'membership', 'learner_profile', 'offering_version', 'training', 'instructor_assignment',
  'profile_field_policy', 'school_data_policy', 'school_settings_version', 'operation', 'audit_event'];

/** Les deux comptes d'essai. Les noms suivent les personnes créées en base (Alex Martin, moniteur ; Léa Morel, première élève). */
export const exampleAccounts = Object.freeze([
  Object.freeze({ username: 'moniteur', email: 'moniteur@example.com', firstName: 'Alex', lastName: 'Martin' }),
  Object.freeze({ username: 'eleve', email: 'eleve@example.com', firstName: 'Léa', lastName: 'Morel' })
]);
const exampleLearners = [['Léa', 'Morel'], ['Noé', 'Favre'], ['Emma', 'Rochat'], ['Lucas', 'Perrin'], ['Sofia', 'Blanc'], ['Hugo', 'Girard']];

function demand(value, message) { if (!value) throw new Error(message); }

export function newExampleOperation(schoolId) {
  demand(uuid.test(schoolId ?? ''), 'École inconnue.');
  return { operationId: randomUUID(), schoolId, issuer,
    accounts: exampleAccounts.map(account => ({ ...account, password: randomBytes(18).toString('base64url'), subject: null })) };
}
export function validateExampleOperation(state, schoolId) {
  demand(uuid.test(state?.operationId ?? '') && state.schoolId === schoolId && state.issuer === issuer && Array.isArray(state.accounts) &&
    state.accounts.length === exampleAccounts.length && exampleAccounts.every((expected, index) => {
      const account = state.accounts[index];
      return account?.username === expected.username && account.email === expected.email && typeof account.password === 'string' &&
        /^[A-Za-z0-9_-]{24,}$/.test(account.password) && (account.subject === null || uuid.test(account.subject));
    }), 'État des comptes d’exemple invalide ou destiné à une autre école.');
  return state;
}

/** Crée ou retrouve les deux comptes ; refuse un compte homonyme qui n'a pas été créé par cette opération. */
export async function ensureExampleAccounts(state, admin, save) {
  await admin.connect();
  let profileReady = false;
  for (const account of state.accounts) {
    let user = await admin.find(account.email);
    if (!user) {
      demand(account.subject === null, 'Compte d’exemple précédemment lié absent ; aucune recréation automatique.');
      if (!profileReady) { await admin.prepareProfile(); profileReady = true; }
      const createdId = await admin.createAccount({ email: account.email, firstName: account.firstName, lastName: account.lastName,
        attributes: { [marker]: [state.operationId] }, password: account.password, temporary: false });
      user = await admin.find(account.email);
      demand(user?.id === createdId, 'Création du compte d’exemple non vérifiable ; état conservé.');
    }
    demand(uuid.test(user.id) && user.username === account.email && user.email === account.email && user.enabled === true &&
      user.attributes?.[marker]?.length === 1 && user.attributes[marker][0] === state.operationId &&
      (account.subject === null || account.subject === user.id), 'Compte d’exemple préexistant non attribuable à cette opération.');
    account.subject = user.id;
    await save(state);
  }
}

/** Transaction sans appel HTTP ; les treize tables retrouvent FORCE RLS avant COMMIT. */
export async function provisionExampleData(pool, state) {
  demand(state.issuer === issuer && state.accounts?.every(account => uuid.test(account.subject ?? '')), 'Comptes d’exemple vérifiés nécessaires.');
  const db = await pool.connect();
  let begun = false;
  try {
    const actual = (await db.query(`SELECT current_database() AS database, current_user AS role, r.rolsuper, r.rolbypassrls
      FROM pg_roles r WHERE r.rolname=current_user`)).rows[0];
    demand(actual?.database === databaseName && actual.role === ownerName && !actual.rolsuper && !actual.rolbypassrls,
      'Données d’exemple réservées au propriétaire non privilégié de drivy_refonte.');
    await db.query('BEGIN'); begun = true;
    await db.query("SET LOCAL lock_timeout='5s'");
    await db.query("SET LOCAL statement_timeout='20s'");
    await db.query(`LOCK TABLE ${tables.map(table => `drivy.${table}`).join(',')} IN ACCESS EXCLUSIVE MODE`);
    const protections = (await db.query(`SELECT relname,relrowsecurity,relforcerowsecurity,pg_get_userbyid(relowner) AS owner FROM pg_class
      WHERE relnamespace='drivy'::regnamespace AND relname=ANY($1::text[])`, [tables])).rows;
    demand(protections.length === tables.length && protections.every(table => table.relrowsecurity && table.relforcerowsecurity && table.owner === ownerName),
      'Protection des tables inattendue.');
    for (const table of tables) await db.query(`ALTER TABLE drivy.${table} NO FORCE ROW LEVEL SECURITY`);
    const school = (await db.query('SELECT name,status FROM drivy.school WHERE id=$1 FOR UPDATE', [state.schoolId])).rows[0];
    demand(school?.name === 'Luc auto école' && school.status === 'ACTIVE', 'L’école doit d’abord être activée par son administrateur.');
    const admin = (await db.query(`SELECT m.id,m.person_id FROM drivy.membership m JOIN drivy.person p ON p.id=m.person_id
      WHERE m.school_id=$1 AND m.status='ACTIVE' AND 'ADMIN'=ANY(m.roles) AND p.display_name='luc'`, [state.schoolId])).rows[0];
    demand(admin, 'Administrateur attendu absent.');
    const done = (await db.query('SELECT command_type,response_data FROM drivy.operation WHERE actor_person_id=$1 AND operation_id=$2',
      [admin.person_id, state.operationId])).rows[0];
    let receipt;
    if (done) {
      demand(done.command_type === 'PROVISION_EXAMPLE_DATA', 'Collision d’opération.');
      receipt = { ...done.response_data, outcome: 'already-committed' };
    } else {
      demand((await db.query('SELECT 1 FROM drivy.learner_profile WHERE school_id=$1 LIMIT 1', [state.schoolId])).rowCount === 0,
        'L’école a déjà des élèves ; un ajout demande une revue opérateur.');
      const instructor = state.accounts.find(account => account.username === 'moniteur');
      const student = state.accounts.find(account => account.username === 'eleve');
      for (const account of state.accounts) {
        demand((await db.query('SELECT 1 FROM drivy.identity_link WHERE issuer=$1 AND subject=$2', [state.issuer, account.subject])).rowCount === 0,
          'Compte d’exemple déjà lié.');
      }
      const teacherPerson = randomUUID(), teacherMember = randomUUID();
      await db.query("INSERT INTO drivy.person(id,display_name,first_name,last_name) VALUES($1,'Alex Martin · exemple','Alex','Martin')", [teacherPerson]);
      await db.query('INSERT INTO drivy.identity_link(issuer,subject,person_id) VALUES($1,$2,$3)', [state.issuer, instructor.subject, teacherPerson]);
      await db.query("INSERT INTO drivy.membership(id,school_id,person_id,roles) VALUES($1,$2,$3,ARRAY['INSTRUCTOR'])", [teacherMember, state.schoolId, teacherPerson]);
      const offering = randomUUID();
      await db.query(`INSERT INTO drivy.offering_version(id,school_id,offering_key,category_code,version,enabled)
        VALUES($1,$2,'example-category-b','B',1,false)`, [offering, state.schoolId]);
      for (const [index, [first, last]] of exampleLearners.entries()) {
        const person = randomUUID(), member = randomUUID(), learner = randomUUID(), training = randomUUID(), display = `${first} ${last} · exemple`;
        // Migration 041 : nom, prénom et contact vivent sur la personne ; le dossier ne garde que son rattachement.
        await db.query('INSERT INTO drivy.person(id,display_name,first_name,last_name,contact_email) VALUES($1,$2,$3,$4,$5)',
          [person, display, first, last, `eleve${index + 1}@example.invalid`]);
        if (index === 0) await db.query('INSERT INTO drivy.identity_link(issuer,subject,person_id) VALUES($1,$2,$3)', [state.issuer, student.subject, person]);
        await db.query("INSERT INTO drivy.membership(id,school_id,person_id,roles) VALUES($1,$2,$3,ARRAY['LEARNER'])", [member, state.schoolId, person]);
        await db.query(`INSERT INTO drivy.learner_profile(id,school_id,person_id,entered_by_membership_id,entry_source)
          VALUES($1,$2,$3,$4,'STAFF_ASSISTED')`, [learner, state.schoolId, person, admin.id]);
        await db.query(`INSERT INTO drivy.training(id,school_id,learner_id,offering_id,offering_key,status,started_on)
          VALUES($1,$2,$3,$4,'example-category-b',$5,current_date-$6::int)`, [training, state.schoolId, learner, offering, index === 4 ? 'PAUSED' : 'ACTIVE', index * 7]);
        await db.query('INSERT INTO drivy.instructor_assignment(id,school_id,training_id,instructor_membership_id,valid_from) VALUES($1,$2,$3,$4,now())',
          [randomUUID(), state.schoolId, training, teacherMember]);
      }
      receipt = { schoolId: state.schoolId, learners: exampleLearners.length, trainings: exampleLearners.length, instructorMembershipId: teacherMember, synthetic: true };
      const payloadHash = createHash('sha256').update(JSON.stringify({ schoolId: state.schoolId, issuer: state.issuer,
        accounts: state.accounts.map(account => ({ username: account.username, subject: account.subject })) })).digest('hex');
      await db.query(`INSERT INTO drivy.operation(actor_person_id,operation_id,school_id,command_type,payload_hash,resource_id,response_data)
        VALUES($1,$2,$3,'PROVISION_EXAMPLE_DATA',$5,$3,$4)`, [admin.person_id, state.operationId, state.schoolId, JSON.stringify(receipt), payloadHash]);
      await db.query(`INSERT INTO drivy.audit_event(id,school_id,actor_person_id,actor_membership_id,operation_id,action,resource_type,resource_id,changed_fields)
        VALUES($1,$2,$3,$4,$5,'OperatorProvisionedFictionalExamples','School',$2,ARRAY['exampleLearners','exampleTrainings','exampleInstructor'])`,
      [randomUUID(), state.schoolId, admin.person_id, admin.id, state.operationId]);
      receipt = { ...receipt, outcome: 'created' };
    }
    for (const table of tables) await db.query(`ALTER TABLE drivy.${table} FORCE ROW LEVEL SECURITY`);
    const final = await db.query(`SELECT bool_and(relrowsecurity AND relforcerowsecurity) AS protected FROM pg_class
      WHERE relnamespace='drivy'::regnamespace AND relname=ANY($1::text[])`, [tables]);
    demand(final.rows[0]?.protected === true, 'Protection RLS non rétablie ; transaction annulée.');
    await db.query('COMMIT'); begun = false;
    return receipt;
  } finally {
    if (begun) await db.query('ROLLBACK').catch(() => {});
    db.release();
  }
}

async function main() {
  demand(process.platform === 'linux' && process.getuid?.() === 0 && process.versions.node.split('.')[0] === '24', 'Exécuter sous Node24, comme root dans le conteneur applicatif.');
  process.umask(0o077);
  const args = process.argv.slice(2);
  demand(args.length === 3 && args[0] === '--apply' && args[1] === '--school-state' && /^\/root\/drivy-refonte-provision-[a-z][a-z0-9-]{1,31}\.json$/.test(args[2]),
    'Usage : --apply --school-state /root/drivy-refonte-provision-<username>.json');
  const school = JSON.parse(await readPrivate(args[2]));
  demand(school.issuer === issuer && school.phase === 'ACCESS_FILE_READY' && uuid.test(school.schoolId ?? ''), 'Provisionnement de l’école inachevé.');
  const migration = parseEnv(await readPrivate('/etc/drivy-refonte/migration.env'));
  const bootstrap = parseEnv(await readPrivate('/etc/drivy-refonte/identity-bootstrap.env'));
  const api = parseEnv(await readPrivate('/etc/drivy-refonte/api.env'));
  demand(api.OIDC_ISSUER === issuer, 'Issuer API différent de la cible autorisée.');
  const connectionString = validateDatabaseURL(migration.MIGRATION_DATABASE_URL);
  demand(bootstrap.KC_BOOTSTRAP_ADMIN_USERNAME === 'refonte-bootstrap' && bootstrap.KC_BOOTSTRAP_ADMIN_PASSWORD?.length >= 32, 'Bootstrap fournisseur absent ou inattendu.');
  let state;
  try { state = validateExampleOperation(JSON.parse(await readPrivate(vaultPath)), school.schoolId); }
  catch (error) {
    if (error.code !== 'ENOENT') throw error;
    state = newExampleOperation(school.schoolId);
    await atomicPrivate(vaultPath, JSON.stringify(state, null, 2) + '\n', true);
  }
  const save = current => atomicPrivate(vaultPath, JSON.stringify(current, null, 2) + '\n');
  await ensureExampleAccounts(state, keycloakAdmin(adminBase, bootstrap.KC_BOOTSTRAP_ADMIN_USERNAME, bootstrap.KC_BOOTSTRAP_ADMIN_PASSWORD), save);
  const { Pool } = require('pg');
  const pool = new Pool({ connectionString, max: 1, connectionTimeoutMillis: 10_000, application_name: 'drivy-example-data' });
  pool.on('error', () => {});
  try { state.seedReceipt = await provisionExampleData(pool, state); } finally { await pool.end(); }
  await save(state);
  console.log(JSON.stringify({ schoolId: state.schoolId, exampleLearners: state.seedReceipt.learners, accounts: state.accounts.length,
    outcome: state.seedReceipt.outcome }));
  console.log('Accès des comptes d’exemple conservés dans le fichier root 0600 prévu.');
}
if (process.argv[1] && realpathSync(resolve(process.argv[1])) === fileURLToPath(import.meta.url)) {
  main().catch(() => { console.error('Données d’exemple refusées. État privé conservé ; reprendre avec les mêmes paramètres après vérification locale. Aucun secret affiché.'); process.exitCode = 1; });
}

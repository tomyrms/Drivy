// #499 sur PostgreSQL réelle : le script de production prépare les rôles techniques, puis toutes les migrations passent
// sous un propriétaire sans CREATEROLE, dans une base neuve. Sans cette préparation, le moteur refuse avant toute migration.
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { Pool } from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { migrate, migrationFilePattern, technicalRolesScript } from '../scripts/migrations.js';

const url = process.env.TEST_DATABASE_URL;
if (!url || new URL(url).pathname !== '/drivy_test') throw new Error('Base de recette drivy_test requise.');
const owner = 'drivy_roles_499_owner', freshDb = 'drivy_roles_499_fresh', guardDb = 'drivy_roles_499_guard';
const technical = ['drivy_app', 'drivy_invitation_mailer', 'drivy_course_worker', 'drivy_billing_worker', 'drivy_billing_mailer'];
const at = (database: string) => { const target = new URL(url); target.pathname = `/${database}`; return target.toString(); };
const admin = new Pool({ connectionString: url });
let script = '', guardDir = '';

async function dropAll() {
  for (const database of [freshDb, guardDb]) await admin.query(`DROP DATABASE IF EXISTS ${database} WITH (FORCE)`);
  await admin.query(`DROP ROLE IF EXISTS ${owner}`);
}

async function asSuperuser<T>(database: string, run: (pool: Pool) => Promise<T>): Promise<T> {
  const pool = new Pool({ connectionString: at(database), max: 1 });
  try { return await run(pool); } finally { await pool.end(); }
}

beforeAll(async () => {
  script = await readFile(new URL(`../../../${technicalRolesScript}`, import.meta.url), 'utf8');
  await dropAll();
  // Reproduit la production : propriétaire des migrations sans CREATEROLE, propriétaire de sa base neuve.
  await admin.query(`CREATE ROLE ${owner} NOLOGIN NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB NOINHERIT`);
  for (const database of [freshDb, guardDb]) await admin.query(`CREATE DATABASE ${database} OWNER ${owner}`);
  guardDir = await mkdtemp(join(tmpdir(), 'drivy-roles-499-'));
});

afterAll(async () => {
  try { await dropAll(); } finally { await admin.end(); if (guardDir) await rm(guardDir, { recursive: true, force: true }); }
});

describe('préparation des rôles techniques (#499)', () => {
  it('prépare chaque rôle avec les attributs de sa migration et ADMIN OPTION pour le propriétaire de la base, deux fois sans effet', async () => {
    // Base courante = base de l'application : le propriétaire visé est celui de la base, sans réglage.
    await asSuperuser(freshDb, async pool => { await pool.query(script); await pool.query(script); });
    const roles = await admin.query(`SELECT rolname,rolcanlogin,rolsuper,rolbypassrls,rolcreaterole,rolcreatedb,rolinherit,rolreplication
      FROM pg_roles WHERE rolname=ANY($1::text[]) ORDER BY rolname`, [technical]);
    expect(roles.rows.map(row => row.rolname)).toEqual([...technical].sort());
    for (const row of roles.rows) {
      expect(row, row.rolname).toEqual({ rolname: row.rolname, rolcanlogin: false, rolsuper: false, rolbypassrls: false,
        rolcreaterole: false, rolcreatedb: false, rolinherit: false, rolreplication: false });
    }
    const memberships = await admin.query(`SELECT parent.rolname,m.admin_option FROM pg_auth_members m
      JOIN pg_roles parent ON parent.oid=m.roleid JOIN pg_roles member ON member.oid=m.member
      WHERE member.rolname=$1 ORDER BY parent.rolname`, [owner]);
    expect(memberships.rows).toEqual([...technical].sort().map(rolname => ({ rolname, admin_option: true })));
  });

  it('laisse appliquer toutes les migrations réelles par un propriétaire sans CREATEROLE', async () => {
    const migrator = new Pool({ connectionString: at(freshDb), options: `-c role=${owner}` });
    try {
      const self = await migrator.query('SELECT current_user,rolsuper,rolcreaterole FROM pg_roles WHERE rolname=current_user');
      expect(self.rows[0]).toEqual({ current_user: owner, rolsuper: false, rolcreaterole: false });
      await migrate(migrator);
      const files = (await readdir(new URL('../migrations/', import.meta.url))).filter(name => migrationFilePattern.test(name));
      const applied = await migrator.query('SELECT count(*)::int AS total FROM public.drivy_migrations');
      expect(applied.rows[0].total).toBe(files.length);
    } finally { await migrator.end(); }
  }, 120_000);

  it('refuse avant toute migration quand un rôle technique manque, en nommant le rôle et le script', async () => {
    const dir = pathToFileURL(guardDir + '/');
    await writeFile(join(guardDir, '001_probe.sql'), 'CREATE TABLE public.roles_499_probe(id integer);');
    await writeFile(join(guardDir, '002_missing_role.sql'), `DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='drivy_roles_499_missing') THEN
  CREATE ROLE drivy_roles_499_missing NOLOGIN NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB NOINHERIT; END IF; END $$;`);
    const migrator = new Pool({ connectionString: at(guardDb), options: `-c role=${owner}` });
    try {
      await expect(migrate(migrator, dir)).rejects.toThrow(/drivy_roles_499_missing.*prepare-technical-roles\.sql/);
      const state = await migrator.query(`SELECT (SELECT count(*)::int FROM public.drivy_migrations) AS applied,
        to_regclass('public.roles_499_probe') IS NULL AS untouched`);
      expect(state.rows[0]).toEqual({ applied: 0, untouched: true });
      // Rôle préparé hors migration : le même lot passe.
      await admin.query('CREATE ROLE drivy_roles_499_missing NOLOGIN NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB NOINHERIT');
      try {
        await migrate(migrator, dir);
        expect((await migrator.query('SELECT count(*)::int AS applied FROM public.drivy_migrations')).rows[0].applied).toBe(2);
      } finally { await admin.query('DROP ROLE drivy_roles_499_missing'); }
    } finally { await migrator.end(); }
  });

  it('refuse un exécutant non superutilisateur, un propriétaire superutilisateur et un rôle aux attributs élargis', async () => {
    const restricted = new Pool({ connectionString: at(freshDb), options: `-c role=${owner}`, max: 1 });
    try { await expect(restricted.query(script)).rejects.toThrow(/technical_roles_superuser_required/); } finally { await restricted.end(); }
    // Exécution dans la base postgres (propriétaire superutilisateur) : rien n'est créé ni accordé.
    await asSuperuser('postgres', pool => expect(pool.query(script)).rejects.toThrow(/technical_roles_owner_invalid/));
    await asSuperuser(freshDb, async pool => {
      await pool.query(`SET drivy.migration_owner='drivy_app'`);
      await expect(pool.query(script)).rejects.toThrow(/technical_roles_owner_invalid/);
    });
    await admin.query('ALTER ROLE drivy_billing_mailer INHERIT');
    try {
      await asSuperuser(freshDb, pool => expect(pool.query(script)).rejects.toThrow(/technical_role_attributes_invalid: drivy_billing_mailer/));
    } finally { await admin.query('ALTER ROLE drivy_billing_mailer NOINHERIT'); }
    await asSuperuser(freshDb, pool => pool.query(script));
  });
});

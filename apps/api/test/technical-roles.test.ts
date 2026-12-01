// #499 : tout rôle créé par une migration est préparé, avec les mêmes attributs, par le script exécuté en superutilisateur avant les migrations.
// Sans base de données : ce contrôle échoue dès qu'une migration ajoute un rôle que infra/deploy/prepare-technical-roles.sql ignore.
import { readFile, readdir } from 'node:fs/promises';
import { describe, expect, it } from 'vitest';
import { migrationFilePattern, rolesCreatedBy, technicalRolesScript } from '../scripts/migrations.js';

const migrationsDir = new URL('../migrations/', import.meta.url);
const script = await readFile(new URL(`../../../${technicalRolesScript}`, import.meta.url), 'utf8');
const attributes = (text: string) => text.trim().toUpperCase().split(/\s+/).sort();

async function migrationRoles(): Promise<Map<string, { file: string; attributes: string[] }>> {
  const roles = new Map<string, { file: string; attributes: string[] }>();
  for (const file of (await readdir(migrationsDir)).filter(name => migrationFilePattern.test(name)).sort()) {
    const sql = await readFile(new URL(file, migrationsDir), 'utf8');
    for (const match of sql.matchAll(/\bCREATE\s+ROLE\s+([a-z_][a-z0-9_]*)\s+([A-Z\s]+?);/gi)) {
      roles.set(match[1]!.toLowerCase(), { file, attributes: attributes(match[2]!) });
    }
  }
  return roles;
}

function preparedRoles(): string[] {
  const list = /technical\s+constant\s+text\[\]\s*:=\s*ARRAY\[([^\]]+)\]/.exec(script);
  if (!list) throw new Error('Liste des rôles techniques introuvable dans le script.');
  return [...list[1]!.matchAll(/'([a-z_][a-z0-9_]*)'/g)].map(match => match[1]!);
}

describe('rôles techniques préparés avant les migrations', () => {
  it('lit les rôles créés par une migration, sans doublon ni identifiant dynamique', () => {
    expect(rolesCreatedBy(`DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='drivy_x') THEN
      CREATE ROLE drivy_x NOLOGIN; END IF; END $$; create role Drivy_Y NOLOGIN; CREATE ROLE drivy_x NOLOGIN;`)).toEqual(['drivy_x', 'drivy_y']);
    expect(rolesCreatedBy("EXECUTE format('CREATE ROLE %I NOLOGIN', name); GRANT drivy_app TO owner;")).toEqual([]);
  });

  it('prépare exactement les rôles que les migrations créent', async () => {
    const roles = await migrationRoles();
    // Garde-fou du contrôle lui-même : les rôles connus au 1er décembre 2026 doivent être détectés.
    expect([...roles.keys()]).toEqual(expect.arrayContaining(['drivy_app', 'drivy_invitation_mailer', 'drivy_course_worker',
      'drivy_billing_worker', 'drivy_billing_mailer']));
    const missing = [...roles.keys()].filter(name => !preparedRoles().includes(name)).map(name => `${name} (${roles.get(name)!.file})`);
    expect(missing, `Rôles créés par une migration et absents de ${technicalRolesScript}`).toEqual([]);
    expect(preparedRoles().filter(name => !roles.has(name)), 'Rôles préparés sans migration qui les crée').toEqual([]);
  });

  it('donne à chaque rôle les attributs déclarés par sa migration', async () => {
    const created = /format\('CREATE ROLE %I ([A-Z\s]+)'/.exec(script);
    expect(created, 'CREATE ROLE du script introuvable').not.toBeNull();
    for (const [name, { file, attributes: declared }] of await migrationRoles()) {
      expect(declared, `${name} (${file})`).toEqual(attributes(created![1]!));
    }
  });
});

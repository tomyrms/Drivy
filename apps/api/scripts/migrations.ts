import { createHash } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import type { Pool, PoolClient } from 'pg';

export const migrationFilePattern = /^\d+[a-z]?_[a-z0-9_]+\.sql$/;
/** Préparation des rôles techniques en superutilisateur, avant toute migration (#499). */
export const technicalRolesScript = 'infra/deploy/prepare-technical-roles.sql';

/** Rôles qu'un fichier de migration crée (`CREATE ROLE <nom>`), dans l'ordre d'apparition et sans doublon. */
export function rolesCreatedBy(sql: string): string[] {
  return [...new Set([...sql.matchAll(/\bCREATE\s+ROLE\s+([a-z_][a-z0-9_]*)/gi)].map(match => match[1]!.toLowerCase()))];
}

/**
 * Sans CREATEROLE, une migration qui crée un rôle absent échoue au milieu de la release (42501).
 * Refuser avant d'appliquer la première migration en attente, en nommant les rôles et le script qui les prépare.
 */
async function requireTechnicalRoles(client: PoolClient, pending: string[]): Promise<void> {
  const required = [...new Set(pending.flatMap(rolesCreatedBy))];
  if (!required.length) return;
  const self = await client.query<{ allowed: boolean }>('SELECT rolsuper OR rolcreaterole AS allowed FROM pg_roles WHERE rolname=current_user');
  if (self.rows[0]?.allowed) return;
  const existing = await client.query<{ rolname: string }>('SELECT rolname FROM pg_roles WHERE rolname=ANY($1::text[])', [required]);
  const missing = required.filter(name => !existing.rows.some(row => row.rolname === name));
  if (missing.length) {
    throw new Error(`Rôles techniques absents : ${missing.join(', ')}. Exécuter ${technicalRolesScript} en superutilisateur PostgreSQL avant de migrer ; aucune migration appliquée.`);
  }
}

export async function migrate(pool: Pool, dir: URL = new URL('../migrations/', import.meta.url)): Promise<void> {
  const client = await pool.connect();
  try {
    await client.query('SELECT pg_advisory_lock(172936,1)');
    await client.query('CREATE TABLE IF NOT EXISTS public.drivy_migrations (name text PRIMARY KEY, sha256 text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())');
    const names = (await readdir(dir)).filter(name => migrationFilePattern.test(name)).sort();
    const pending: { name: string; sql: string; hash: string }[] = [];
    for (const name of names) {
      const sql = await readFile(new URL(name, dir), 'utf8');
      const hash = createHash('sha256').update(sql).digest('hex');
      const applied = await client.query<{ sha256: string }>('SELECT sha256 FROM public.drivy_migrations WHERE name=$1', [name]);
      if (applied.rows[0]) {
        if (applied.rows[0].sha256 !== hash) throw new Error(`Migration déjà appliquée modifiée : ${name}`);
        continue;
      }
      pending.push({ name, sql, hash });
    }
    await requireTechnicalRoles(client, pending.map(migration => migration.sql));
    for (const { name, sql, hash } of pending) {
      await client.query('BEGIN');
      try {
        await client.query(sql);
        await client.query('INSERT INTO public.drivy_migrations(name,sha256) VALUES ($1,$2)', [name, hash]);
        await client.query('COMMIT');
      } catch (error) { await client.query('ROLLBACK'); throw error; }
    }
  } finally { await client.query('SELECT pg_advisory_unlock(172936,1)'); client.release(); }
}

#!/usr/bin/env bash
# #499 : preuve sur un cluster PostgreSQL neuf, avant tout test. Aucun rôle Drivy n'y existe encore ;
# infra/deploy/prepare-technical-roles.sql les prépare en superutilisateur, puis le vrai moteur (npm run migrate)
# applique toutes les migrations sous un propriétaire sans CREATEROLE, comme en production.
# Le mot de passe du propriétaire jetable est tiré ici, masqué, et ne transite que par stdin et l'environnement du moteur.
set -euo pipefail
container="${POSTGRES_CONTAINER:?conteneur PostgreSQL du job requis}"
admin() { docker exec -i "$container" psql -X -q -At -v ON_ERROR_STOP=1 -U drivy_test "$@"; }

existing=$(admin -d drivy_test -c "SELECT count(*) FROM pg_roles WHERE rolname LIKE 'drivy\_%' AND rolname <> 'drivy_test'")
if [ "$existing" != 0 ]; then
  echo "Des rôles Drivy existent déjà : la preuve d'environnement neuf doit précéder tout test." >&2
  exit 1
fi

credential=$(openssl rand -hex 24)
if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::add-mask::$credential"; fi
admin -d drivy_test <<SQL
CREATE ROLE drivy_fresh_owner LOGIN PASSWORD '$credential' NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB NOINHERIT;
CREATE DATABASE drivy_fresh OWNER drivy_fresh_owner;
SQL

# Deux passes : la seconde, comme à chaque release, ne doit rien changer ni échouer.
admin -d drivy_fresh < infra/deploy/prepare-technical-roles.sql
admin -d drivy_fresh < infra/deploy/prepare-technical-roles.sql

MIGRATION_DATABASE_URL="postgres://drivy_fresh_owner:$credential@127.0.0.1:${POSTGRES_PORT:-5432}/drivy_fresh" npm run migrate --workspace @drivy/api

expected=$(ls apps/api/migrations | grep -cE '^[0-9]+[a-z]?_[a-z0-9_]+\.sql$')
applied=$(admin -d drivy_fresh -c 'SELECT count(*) FROM public.drivy_migrations')
if [ "$applied" != "$expected" ]; then
  echo "Migrations appliquées : $applied sur $expected." >&2
  exit 1
fi
echo "Cluster neuf : rôles techniques préparés, $applied migrations appliquées sans CREATEROLE."

admin -d drivy_test <<'SQL'
DROP DATABASE drivy_fresh WITH (FORCE);
DROP ROLE drivy_fresh_owner;
SQL

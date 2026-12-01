-- Rôles techniques que les migrations supposent (#499). Exécution en superutilisateur PostgreSQL, avant toute migration :
--   runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 -d drivy_refonte < prepare-technical-roles.sql
-- Le propriétaire des migrations n'a pas CREATEROLE : sans cette préparation, une migration qui crée un rôle échoue (42501).
-- Idempotent : relancé à chaque release, il crée seulement ce qui manque, ne retire rien et n'attribue aucun mot de passe.
-- Chaque rôle reçoit exactement les attributs de sa migration ; un rôle existant aux attributs différents est refusé.
-- Le propriétaire des migrations reçoit ADMIN OPTION, comme s'il avait créé le rôle lui-même (001 en a besoin pour drivy_app).
-- Ce propriétaire est le réglage drivy.migration_owner s'il est fourni, sinon le propriétaire de la base courante.
-- Les rôles de connexion des services (prepare-invitation-mailer.sql, prepare-course-worker.sql…) restent à part.
-- Une migration qui crée un nouveau rôle doit l'ajouter ici : technical-roles.test.ts et le moteur de migration le vérifient.
BEGIN;
-- Les rappels « déjà membre » d'une relance ne sont pas des erreurs.
SET LOCAL client_min_messages = warning;
DO $roles$
DECLARE
  technical constant text[] := ARRAY['drivy_app', 'drivy_invitation_mailer', 'drivy_course_worker',
                                     'drivy_billing_worker', 'drivy_billing_mailer'];
  owner_name text := coalesce(nullif(current_setting('drivy.migration_owner', true), ''),
                              (SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = current_database()));
  role_name text;
BEGIN
  IF NOT (SELECT rolsuper FROM pg_roles WHERE rolname = current_user) THEN
    RAISE EXCEPTION 'technical_roles_superuser_required';
  END IF;
  -- Un propriétaire superutilisateur signale une exécution dans la mauvaise base (postgres) : rien n'est créé.
  IF owner_name = ANY(technical) OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname = owner_name AND NOT rolsuper) THEN
    RAISE EXCEPTION 'technical_roles_owner_invalid';
  END IF;
  FOREACH role_name IN ARRAY technical LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = role_name) THEN
      EXECUTE format('CREATE ROLE %I NOLOGIN NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB NOINHERIT', role_name);
    END IF;
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = role_name
               AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolinherit OR rolreplication)) THEN
      RAISE EXCEPTION 'technical_role_attributes_invalid: %', role_name;
    END IF;
    EXECUTE format('GRANT %I TO %I WITH ADMIN OPTION', role_name, owner_name);
  END LOOP;
END
$roles$;
COMMIT;

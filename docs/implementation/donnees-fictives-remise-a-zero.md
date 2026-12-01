# Remise à zéro et données fictives (issue #500)

Ordre exact pour repartir d'une base `drivy_refonte` vide et recharger l'école d'essai « Luc auto école ». Chaque étape suppose la précédente terminée et vérifiée. Rien ici n'est implicite : la remise à zéro du homelab exige une demande du porteur et une sauvegarde préalable (AGENTS.md).

Les scripts sont ceux d'`infra/deploy/` **de la release déployée** : leur schéma doit être celui des migrations appliquées. Le test `apps/api/test/example-data-provisioning.integration.test.ts` rejoue les étapes 6 et 8 à 13 sur une base neuve à chaque changement du serveur, des migrations ou d'`infra/deploy/` (job « Contrats, droits et PostgreSQL ») : une dérive du schéma ou du realm le fait échouer. L'étape 14 (configuration de l'API) n'y est pas couverte.

## Ce qui a changé le 1er décembre 2026

- Le realm `drivy` se connecte par e-mail (`registrationEmailAsUsername`) : un compte sans e-mail est refusé. `provision-school.mjs` exige `--email` ; l'identifiant Keycloak est cet e-mail, `--username` reste le nom affiché et le nom des fichiers d'état. Son état passe en `schemaVersion: 2` : un état d'avant (sans e-mail) est refusé, jamais complété.
- `provision-example-data.mjs` crée lui-même les comptes `moniteur@example.com` et `eleve@example.com` (mots de passe aléatoires, coffre root 0600) puis les données. Il remplace les copies adaptées à la main le 30 novembre 2026.
- Migration 041 : nom, e-mail, téléphone, date de naissance et adresse de l'élève vivent sur `drivy.person`. Les scripts SQL lisent et écrivent la personne, plus le dossier `learner_profile`.

## Ordre

1. **Sauvegarde vérifiée** de `drivy_refonte` (CT113, `pg_dump -Fc`), relue par `pg_restore --list`. Ne journaliser que des comptes et des empreintes.
2. **Arrêt des services** sur CT114 : `drivy-refonte-api`, `drivy-refonte-web`, `drivy-refonte-course-worker`. Vérifier qu'aucun n'est `active` et qu'aucune connexion `drivy%` ne reste sur la base.
3. **Archivage des états de l'opération précédente** sur CT114, hors de `/root` (ils désignent une école qui va disparaître) :
   `/root/drivy-refonte-provision-luc.json`, `/root/drivy-refonte-luc-initial-password.txt`, `/root/drivy-example-accounts.json`.
4. **Comptes Keycloak** : ils survivent à la remise à zéro de la base. Supprimer `luc@example.com`, `moniteur@example.com` et `eleve@example.com` dans la console d'administration du realm `drivy`. Sinon les scripts refusent (« Compte préexistant non attribuable à cette opération ») sans rien modifier. Le compte du porteur n'est pas touché.
5. **Base vide** (CT113, superutilisateur, une transaction) :
   ```sql
   SET lock_timeout = '10s';
   DROP SCHEMA drivy CASCADE;
   DROP TABLE public.drivy_migrations;
   DROP EXTENSION IF EXISTS btree_gist;
   ```
6. **Rôles techniques puis migrations.** Les rôles survivent à la base vide, mais la commande de #499 les vérifie et redonne ADMIN OPTION au propriétaire : `runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 -d drivy_refonte < /root/drivy-deploy/prepare-technical-roles.sql` (CT113, voir `deploiement-refonte.md` § 3). Puis les migrations sous le rôle propriétaire (`MIGRATION_DATABASE_URL` de `/etc/drivy-refonte/migration.env`), jusqu'à la tête. Contrôle : `public.drivy_migrations` compte autant de lignes que `apps/api/migrations/` de la release (82 au 1er décembre 2026, après #504) et toute table `drivy` à RLS l'a forcée.
7. **Opérateurs de plateforme** : la table `platform_operator` est vide. Les remettre en service (`install-api-release.py --apply … --bootstrap-operators`, voir `console-operateurs-20261113.md`) avant d'ouvrir une école par code. Ce n'est pas une donnée fictive.
8. **Compte et école de luc** (CT114, root, Node 24) :
   ```sh
   node /root/drivy-deploy/provision-school.mjs --apply --username luc --email luc@example.com \
     --school-name "Luc auto école" --contact-email luc@example.com \
     --operator <opérateur> --authorization-reference "<référence de la demande>"
   ```
   Résultat : compte `luc@example.com` avec mot de passe temporaire (fichier root 0600), école `DRAFT`, rôle `ADMIN`. En cas d'interruption, relancer la même commande : l'état reprend à sa phase.
9. **Activation par luc**, comme dans le web : première connexion avec le mot de passe temporaire, qui fait choisir le sien sur les pages de Keycloak. Depuis #501, le formulaire de `/app` propose « Continuer » vers ces pages ; tant que ce web n'est pas déployé, passer par la console de compte Keycloak (`connexion-action-requise-501.md`). Puis adoption des textes de données proposés et activation de l'école. L'école doit être `ACTIVE` avant l'étape suivante.
10. **Comptes d'exemple et premiers élèves** (CT114, root) :
    ```sh
    node /root/drivy-deploy/provision-example-data.mjs --apply --school-state /root/drivy-refonte-provision-luc.json
    ```
    Crée moniteur et élève (connexion par e-mail, mots de passe dans `/root/drivy-example-accounts.json`), le moniteur Alex Martin, six élèves « · exemple » et leurs formations. Relancer est sans effet (`already-committed`).
11. **Leçons d'exemple** (CT113, superutilisateur) : `psql -X -v ON_ERROR_STOP=1 -d drivy_refonte -f provision-example-lessons.sql` (21 leçons).
12. **Volume** : `psql … -v dry_run=1 -f provision-volume-data.sql` (doit finir par `volume seed: dry run, transaction rolled back`), puis sans `dry_run` (80 élèves de plus, environ 1 200 leçons).
13. **Libellés réalistes** : `psql … -v dry_run=1 -f provision-realistic-labels.sql`, puis sans `dry_run` (plus aucun « exemple » à l'écran).
14. **Messagerie de l'école recréée** (CT114, root). Sur le homelab, `MESSAGING_MODE=qualification` n'ouvre la messagerie qu'aux écoles listées dans `MESSAGING_QUALIFICATION_SCHOOL_IDS` de `/etc/drivy-refonte/api.env`. La liste porte l'identifiant de l'école d'avant la remise à zéro. Sans mise à jour, toute route de messagerie de la nouvelle école répond 503 `MESSAGING_NOT_ENABLED`, avant même l'authentification. C'est arrivé du 30 novembre au 1er décembre 2026.
    - Copier le fichier en le datant : `cp -p /etc/drivy-refonte/api.env /root/api.env.before-messaging-<horodatage UTC>`.
    - Remplacer l'ancien identifiant par celui de l'école recréée, donné par `SELECT id FROM drivy.school` sur CT113. Garder `MESSAGING_MODE=qualification`, et les droits `root:root 0600`.
    - Ne pas ajouter d'autre école : la liste en accepte cent au plus.
15. **Redémarrage des services** puis contrôle par l'API :
    - connexion réelle de luc, du moniteur et de l'élève ;
    - liste des élèves ;
    - une leçon de Léa Morel lisible par l'élève ;
    - `GET /v1/schools/<école>/messaging/conversations` : 200 en session luc, avec `x-drivy-expected-person-id` et `x-drivy-expected-access-epoch`, et 401 sans session, jamais 503.

Les scripts SQL refusent une seconde exécution ; seule une nouvelle remise à zéro les rejoue. Aucun d'eux n'écrit de position GPS ni de mot de passe.

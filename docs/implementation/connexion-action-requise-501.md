# Connexion web d'un compte à finaliser (#501)

Date : 1er décembre 2026. Branche `tomyrms/drivy-501-mdp-temporaire`. Rien déployé, homelab non touché.

## Cause

Le formulaire de `/app` se connecte par le password grant (`/app/bff/password-login`). Keycloak refuse ce grant à tout compte qui porte une action requise (`UPDATE_PASSWORD` posé par un mot de passe temporaire, `UPDATE_PROFILE`, `VERIFY_EMAIL`…) avec `invalid_grant` / `Account is not fully set up`, et seulement après avoir validé le mot de passe. Le BFF traduisait tout `invalid_grant` en `INVALID_CREDENTIALS`, d'où « E-mail ou mot de passe incorrect ». Les comptes créés par `infra/deploy/provision-school.mjs` portent justement `UPDATE_PASSWORD`.

## Décisions

- `server/oidc.ts` distingue `AccountSetupRequired` d'après `error_description` ; le refus d'un mauvais mot de passe reste `INVALID_CREDENTIALS`. Comme Keycloak ne renvoie ce motif qu'avec le bon mot de passe, la réponse n'apprend rien à qui ne le connaît pas.
- Le BFF répond `403 ACCOUNT_SETUP_REQUIRED` sur la connexion, la création de compte par code (`/app/bff/accounts`, qui garde alors le code d'ouverture ou d'invitation dans la session anonyme) et la reconfirmation d'identité (`/app/bff/reauthenticate`, la session reste ouverte). Aucune session n'est ouverte.
- L'action requise se résout sur les pages de Keycloak, seules à savoir le faire sans copier ses règles : bouton « Continuer » → `/app/bff/login` (parcours hébergé existant, PKCE, `returnTo` filtré par le serveur) → page Keycloak → `/app/bff/callback` → session. Le mot de passe saisi ne part pas avec la redirection ; il est effacé du formulaire. Un code d'ouverture revient sur `/app/ouvrir`, une invitation en attente sur `/app/invitation`, la console sur sa page.
- Même traitement pour toutes les actions requises : le message ne nomme pas l'action (« Finalisez votre compte », « Une étape vous attend, par exemple choisir votre propre mot de passe. »).
- Un retour du parcours hébergé sans session (`/app?auth=failed|expired`) s'affiche dans le formulaire puis est retiré de l'URL.
- Vérifier l'e-mail exige un envoi : sans SMTP, Keycloak affiche une erreur d'envoi. Le thème Drivy remplace ce libellé par « Aucun e-mail ne peut être envoyé pour le moment. Demandez à votre école de confirmer votre adresse. ». Rien ne dépend d'un envoi : l'école lève l'action (ou coche l'e-mail vérifié) dans l'administration de Keycloak.

## Preuves

- `apps/web/test/account-setup-501.test.tsx` (11 tests) : faux Keycloak HTTP avec le vrai `createIdentityProvider`, BFF de bout en bout (connexion, retour hébergé, création par code, reconfirmation), messages et redirection côté client.
- Preuve manuelle contre Keycloak 26.7.4 jetable avec le realm et le client de production (`infra/deploy/drivy-realm.json`) et le vrai `buildWebApp` : mot de passe temporaire et profil à compléter résolus de bout en bout (nouveau mot de passe accepté par le formulaire, ancien refusé) ; mauvais mot de passe d'un compte temporaire toujours « incorrect » ; e-mail à vérifier signalé, puis erreur d'envoi faute de SMTP.

## Restes

- Déployer le web et le thème identity (non fait, homelab non touché). Le libellé surchargé du thème n'a pas été revu dans un conteneur.
- L'app iOS a le même défaut (`apps/ios/Drivy/Identity/PasswordAuthorization.swift`, `invalid_grant` → identifiants invalides) : hors périmètre de cette issue web.

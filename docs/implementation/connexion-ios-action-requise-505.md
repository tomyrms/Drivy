# Connexion iOS d'un compte à finaliser (#505)

Date : 1er décembre 2026. Branche `tomyrms/drivy-505-ios-mdp-temporaire`. Rien déployé, homelab non touché, aucun envoi d'e-mail.

## Cause

Même défaut que sur le web (#501, note `connexion-action-requise-501.md`). Le formulaire de l'app se connecte par le password grant de Keycloak (`AppAuthPasswordAuthorization`). Keycloak refuse ce grant à tout compte qui porte une action requise (`UPDATE_PASSWORD` posé par un mot de passe temporaire, `UPDATE_PROFILE`, `VERIFY_EMAIL`…). Il répond alors `invalid_grant` / `Account is not fully set up`, et seulement après avoir vérifié le mot de passe. L'app traduisait tout `invalid_grant` en `IdentityFailure.invalidCredentials`, d'où « E-mail ou mot de passe incorrect. ».

## Décisions

- L'app parle directement à Keycloak, sans BFF. L'équivalent du `403 ACCOUNT_SETUP_REQUIRED` du web est donc `IdentityFailure.accountSetupRequired`, déduit par `AppAuthPasswordAuthorization.failure` du champ structuré `error_description` de la réponse OAuth, sans tenir compte de la casse. On ne lit jamais le message localisé. Tout autre `invalid_grant` reste `invalidCredentials`. Un 429, un 408 ou un 5xx gardent la priorité.
- Message : « Finalise ton compte : une étape t'attend, par exemple choisir ton propre mot de passe. ». C'est le libellé du web au tutoiement de l'app. Il ne nomme pas l'action. Il s'affiche comme une étape (`DrivyInlineMessage`, ton accent), pas comme une erreur (pas de triangle rouge).
- Le bouton principal devient « Continuer » (`school-sign-in-continue` sur l'accueil, `access-continue-setup` dans « J'ai un code »). Il ouvre la page de connexion de l'école par le parcours navigateur existant (AppAuth, `ASWebAuthenticationSession` éphémère, PKCE S256, redirection de l'app). Cette page fait faire l'étape demandée puis revient connectée. La session n'est annoncée qu'après son écriture dans le Trousseau, comme pour les autres connexions.
- Seul l'e-mail préremplit la page (`login_hint`, 320 caractères au plus). Le mot de passe saisi dans l'app ne l'accompagne pas et la feuille du code l'efface. La personne le retape sur la page de l'école, qui seule sait appliquer les règles de Keycloak.
- Page fermée avant la fin : l'étape reste à finir, son message et « Continuer » restent affichés. Une autre saisie de l'e-mail ou du mot de passe redemande la connexion. Un mauvais mot de passe reste « incorrect ».
- « J'ai un code » : le code, l'aperçu et le nom saisi à la création du compte sont gardés. Après la page de l'école, le code poursuit comme après une connexion par le formulaire (invitation, ouverture d'école).
- Vérifier l'e-mail : sans SMTP, la page de l'école affiche le libellé du thème livré par #502 (« Aucun e-mail ne peut être envoyé pour le moment. Demandez à votre école de confirmer votre adresse. »). Rien dans l'app n'envoie d'e-mail. L'école lève l'action dans l'administration de Keycloak.
- Aucun changement d'API ni de realm : le client `drivy-apple` a déjà le flux standard et la redirection `ch.drivy.qualification:/oauth/callback`, utilisés par la connexion par navigateur.

## Preuves

- Tests métier (`DrivyTests/NativeAccountTests.swift`) :
  - classement de `invalid_grant` selon le libellé et priorité du transport ;
  - rien n'est rangé quand une étape reste à finir ;
  - « Continuer » se connecte par la page préremplie avec l'e-mail seul ;
  - page fermée : l'étape reste ;
  - `login_hint` présent, PKCE S256, aucun mot de passe ;
  - la feuille du code garde le code et la destination puis poursuit ;
  - une autre saisie efface l'étape.
- Tests UI :
  - `SchoolRootEntryTests.testAccountWithAPendingStepIsNotRefusedAsIncorrectAndContinuesToTheSchool` : vraie racine, fixture `account-setup`. Le mot de passe temporaire est une valeur aléatoire du run. Un mauvais mot de passe s'affiche « incorrect ». Le temporaire affiche l'étape et « Continuer ». La page de l'école synthétique, appelée avec l'e-mail saisi, revient connectée sur l'école.
  - `SchoolSignInFeedbackUITests.testAccountSetupIsAStepToFinishNotAnError` : écran `sign-in-setup`, également capturable par `scripts/ios/capture-screens.sh`.

## Restes

- Aucun essai contre le vrai Keycloak ni sur appareil depuis le simulateur. À qualifier sur iPhone et iPad avec un compte au mot de passe temporaire :
  - la page de l'école s'ouvre préremplie ;
  - le nouveau mot de passe est choisi ;
  - le retour se fait connecté ;
  - VoiceOver annonce l'étape et « Continuer ».
- Déploiement : rien côté serveur. L'app corrigée s'installe par l'IPA ; le thème identity de #502 reste à déployer pour le libellé sans SMTP.

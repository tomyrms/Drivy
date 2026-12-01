# R08 — qualification multi-écoles, migration et réinitialisations (#470)

Note du 1er décembre 2026. Epic [#465](https://github.com/tomyrms/Drivy/issues/465), contrat serveur [r08-contrat-serveur-20261111.md](r08-contrat-serveur-20261111.md).

R08 est fusionné et déployé depuis la release `4f22bc33` (22 novembre). Cette note relie chacun des neuf scénarios de #470 à sa preuve, ou à la limite qui reste. Elle n'annonce rien qui n'ait été exécuté. Les essais sur appareil physique restent au porteur ; la liste est en fin de note.

## Modèle qualifié

- **L'école** a une politique, `personalization_allowed`. La valeur par défaut est `false` : la visibilité est imposée. L'école a aussi ses valeurs de référence (ordre et visibilité). Seul son administrateur les change.
- **Le compte** (une personne) porte son ordre manuel, sa visibilité personnelle, son mode MANUAL ou SMART et son apprentissage (génération et borne). Ces réglages valent pour toutes ses écoles et tous ses appareils.
- **La palette effective** est calculée par le serveur. Elle suit l'ordre personnel, ou celui de l'école à défaut, filtré par la visibilité effective. Dans une école qui impose sa visibilité, la visibilité personnelle reste gardée en réserve sans être appliquée.

## Matrice des neuf scénarios

Abréviations des fichiers de test :

- **PG** : `apps/api/test/observation-r08-qualification.integration.test.ts`, sur PostgreSQL réelle.
- **PREF**, **LEARN**, **MIG** : `observation-preferences`, `observation-learning` et `observation-preferences-migration.integration.test.ts`, sur PostgreSQL réelle.
- **WEB** : `apps/web/test/signals-preferences-page.test.tsx`, `observation-preferences-model.test.ts` et `observation-preferences-guards.test.ts`.
- **iOS** : XCUITest `SchoolObservationPreferencesUITests` de la PR #492 (#469), sur simulateur iPhone SE et iPad.

| # | Scénario | Preuve | Limite restante |
|---|---|---|---|
| 1 | A libre, B imposée, même compte | PG scénario 1 : même ordre et même mode des deux côtés, seule la visibilité diffère ; ordre relatif commun conservé ; retour à A avec les choix personnels. PREF « le compte est commun à ses écoles ». iOS `testAccountPreferencesReadOnAnotherDevice`. | Pas encore essayé avec de vrais comptes sur le serveur déployé. |
| 2 | Deux moniteurs et un administrateur | PG scénario 2 : trois comptes indépendants ; aucune route, aucun paramètre ni aucun corps ne vise le compte d'autrui (400 ou 404) ; la politique est réservée à l'administrateur de l'école. Un moniteur reçoit 403, et l'administrateur d'une autre école 404 sans que l'école soit révélée. WEB, matrice des rôles. | — |
| 3 | Verrouillage pendant une édition | PG scénario 3 : passage de libre à imposé depuis un autre appareil. L'enregistrement de visibilité reçoit 403 `OBSERVATION_PERSONALIZATION_DISABLED`, sans rien écrire. Le rejeu hors ligne ne fait pas de faux succès. L'ordre reste accepté, et le choix personnel est retrouvé au retour à libre. WEB « Refus du serveur pendant une modification ». iOS `testOfflineWriteIsRejectedWhenSchoolImposesVisibilityThenPersonalChoicesReturn`. | — |
| 4 | Migration | MIG couvre : école sans configuration ; configuration existante laissée imposée ; compte mono-école ; écoles identiques ou divergentes ; ancien mode intelligent divergent ; compte déjà initialisé jamais écrasé ; ancien client de `/observation-themes` et de `/observation-ranking` ; ancien droit `MANAGE_OBSERVATION_THEMES`. **Ajouté** : relancer le migrateur ne rejoue rien (registre, politiques, comptes et droits identiques). **Corrigé côté web** : l'ancien droit n'est plus proposé dans l'éditeur des accès ni montré comme un accès effectif (WEB « Ancien droit »). | — |
| 5 | Réinitialisation de présentation | PREF « réinitialisation personnelle de la présentation » : la référence attendue est copiée, le mode et l'apprentissage ne changent pas. En école imposée, le moniteur est refusé et l'administrateur accepté. Le reset du compte est distinct de celui de l'école. **Ajouté** (PG scénario 7) : un administrateur rétrogradé moniteur perd ce reset en école imposée. | — |
| 6 | Réinitialisation d'apprentissage | LEARN : la borne est durable et l'historique n'est jamais relu (reclassement du jour, OFF puis ON, mode manuel). La course avec un recalcul déjà démarré n'écrit rien de périmé. PG scénario 6 : un geste ancien livré tardivement par la vraie route ne compte pas, et rien n'est supprimé. | — |
| 7 | Synchronisation | **Ajouté** (PG scénario 7) : un administrateur rétrogradé perd la politique et le reset imposé, mais garde son ordre. Une adhésion révoquée ferme l'école : lecture 403, écritures et rejeu 404. Le compte et les observations ne sont pas effacés, l'autre école lit les mêmes préférences, et les gestes de l'école quittée ne sont plus relus ; à la réintégration, tout est retrouvé. Deux appareils écrivant en même temps depuis A et B sur la même version donnent un 200 et un 412 `VERSION_CONFLICT`, sans fusion (trois tours). Un reset de présentation et un reset d'apprentissage simultanés : l'un ou l'autre passe, jamais un mélange. WEB « Un envoi au sort incertain n'est jamais Enregistré » et « Le brouillon d'un autre compte n'est jamais affiché ». iOS `testAccountsAndSchoolsKeepTheirOwnState` (changement d'identité) et `testOfflineWrite…` (API indisponible, dernier état confirmé). | Réseau réel coupé puis rétabli sur appareil, et modification web relue sur un iPhone réel : à faire par le porteur. |
| 8 | Leçon en cours | **Ajouté** (PG scénario 8) : pendant une leçon en cours, l'école impose sa visibilité et masque un thème, l'ordre change ailleurs et l'apprentissage est recommencé. Leçon, observations et brouillon de bilan restent inchangés : leur empreinte, calculée ligne par ligne, est la même avant et après. La file d'observations est reçue en entier, y compris un geste sur le thème masqué entre-temps, et le rejeu rend le même objet. iOS `testPaletteStaysInPlaceDuringRemoteChangeAndAfterRestart` : la palette reste en place, puis la reprise se fait après fermeture. | Voir la limite du rang ci-dessous. Une vraie leçon sur appareil reste au porteur. |
| 9 | Présentation | WEB : un moniteur accède à Mon compte › Préférences › Signalements sans la console d'administration. La présentation se règle par rôle et par politique, avec « Géré par l'école » et « Masqué ». Les boutons Monter et Descendre sont nommés, et aucun texte explicatif n'est ajouté. iOS : l'écran est absent pour l'élève ; la lecture et les traits d'accessibilité, les tailles M et XXXL et l'iPad passent par `testLabelsTraitsReadingOrderAndAccessibleTextSizes` et `testMaximumAccessibleTextSize`. | VoiceOver réel, glisser au doigt, clavier physique sur le web, clair et sombre sur appareil : essais du porteur. |

## Limite identifiée : rang d'un geste mis en file

`palette_position` est calculé par le serveur à la réception (`palettePosition()` dans `capture-observations.ts`) ; l'app ne l'envoie pas. Un geste resté hors ligne puis livré après un changement à distance reçoit donc le rang de sa tuile dans la palette *actuelle* du serveur. Ce n'est pas forcément le rang affiché au moment du geste. Si la tuile n'est plus visible, le rang est nul (prouvé par PG scénario 8).

L'effet porte seulement sur le classement intelligent : le compteur d'usage du thème est intact, mais l'indice de position peut être un peu faux pour ce geste. Aucune observation n'est perdue ni modifiée. Je ne corrige pas cette limite ici : la corriger obligerait l'app à envoyer le rang affiché, donc à changer le contrat et les clients. À reprendre seulement si le classement s'en montre sensible.

## Anciens clients, ordre des migrations et reprise

- **Migration** : `20261111_observation_preferences` est déjà appliquée sur le homelab (release `4f22bc33`, 22 novembre). Elle laisse toutes les écoles existantes en visibilité imposée, avec leur configuration intacte. Elle reprend un classement intelligent unique ou identique. Si plusieurs configurations divergent, elle garde les candidats ; la personne choisit une fois, dans le Profil, hors leçon. Relancer le migrateur ne rejoue rien.
- **Anciens clients** : `/observation-themes` reste lisible. Un ancien client qui n'envoie pas `personalizationAllowed` laisse la politique inchangée. `/observation-ranking` garde sa forme et écrit désormais le compte. L'ancienne table `observation_ranking` n'est plus modifiable par le service.
- **Ancien droit** : `MANAGE_OBSERVATION_THEMES` reste enregistré mais n'ouvre rien (décision 3 du 11 novembre). Le web ne le propose plus et ne l'affiche plus comme un accès effectif. Un membre qui le porte le garde tel quel à l'enregistrement de ses accès.
- **Ordre de mise en service** : l'API avant les apps, comme pour toute release. Le correctif de ce lot ne touche que le web : il ne demande ni migration ni nouvelle IPA. Rien n'est déployé par ce lot.

## Parcours d'essai pour Tomas (iPhone et iPad, IPA signée)

Prérequis : deux écoles où le même compte de moniteur est actif (A et B), un compte administrateur de A et un compte élève.

1. **École libre** : dans le web administrateur de A, autoriser la personnalisation. Sur iPhone, Profil → Paramètres → Signalements : glisser un thème au doigt, en masquer un, enregistrer. Le relire sur iPad, puis dans le web moniteur (Mon compte › Préférences › Signalements).
2. **Bascule imposée** : dans le web de A, imposer la visibilité pendant que l'écran est ouvert sur l'iPhone. Un enregistrement de visibilité doit être refusé avec un message, sans « Enregistré ». L'ordre doit rester modifiable. Revenir à libre : le choix masqué revient.
3. **École B** : passer à B dans l'app. Le même ordre apparaît, avec la visibilité de B.
4. **Hors ligne** : en mode avion, modifier l'ordre, puis rétablir le réseau. On attend soit « Enregistré » après reçu, soit un refus clair, jamais un faux succès.
5. **Leçon en cours** : ouvrir Signaler pendant une leçon. Pendant ce temps, changer la politique ou l'ordre depuis le web. La palette ne bouge pas pendant la leçon, les signalements faits en mode avion sont reçus et le bilan est intact.
6. **Recommencer l'apprentissage** : l'action est discrète, demande une confirmation, ne touche ni l'ordre ni le mode, et ne supprime aucune observation.
7. **Accessibilité** : VoiceOver sur iPhone et iPad (libellés, ordre de lecture, déplacement d'un thème par les actions VoiceOver), mode clair et mode sombre, grande taille de texte.
8. **Élève** : l'écran Signalements est absent.

## Exécuté

Les huit cas XCUITest cités ci-dessus passent sur le candidat `b11cdf98`, qui contient #492 : 8 sur 8 sur iPhone, puis 8 sur 8 sur l'iPad Air 11 pouces (M4) ([run 46668668725](https://github.com/tomyrms/Drivy/actions/runs/46668668725)). Le candidat final est la tête de la PR rebasée sur `14c7999b` : ses arbres `apps/ios` (`3e4d01ab`) et `apps/api` (`e2d0d789`) sont identiques à ceux de `b11cdf98`, seuls le web et la documentation diffèrent, et ils sont rejoués par la CI de la PR. Le détail des suites locales est dans la section du 1er décembre 2026 de [STATUS.md](STATUS.md).

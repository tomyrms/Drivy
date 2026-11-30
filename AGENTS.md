# Drivy — réalisation de la refonte

## Référence et mandat

Lire `Drivy_Conception_v3_17_2026-09-20/COMMENCER_ICI.md`, puis la règle, le contrat et les scénarios du parcours travaillé. Le dossier de conception est une livraison conservée avec son manifeste : écrire les décisions d'implémentation dans `docs/implementation/`.

Le porteur a autorisé la réalisation le 24 septembre 2026 : base vide, aucun import de l'ancien projet ; compilation Apple sur GitHub Actions, IPA non signé puis signature et installation par lui avec iLoader. À sa demande, l'ancien dépôt est renommé `tomyrms/Drivy-old` et reste privé ; `tomyrms/Drivy` est un nouveau dépôt public avec un historique neuf. Ne jamais y transférer les anciennes branches ou leurs exports de sessions. Après l'initialisation, développer sur une branche de travail ; aucun déploiement du service public n'est implicite. Le 28 septembre 2026, le porteur a autorisé les déploiements sur le homelab pour la phase 2, chacun précédé d'une sauvegarde de la base.

## Construction

- Swift natif iPhone/iPad, web distinct, TypeScript/Fastify et PostgreSQL. Android ultérieurement.
- Construire des parcours verticaux. Les 101 concepts documentés ne sont pas un plan de 101 tables.
- UI et communication françaises ; identifiants anglais. Accessibilité, erreurs et persistance font partie du parcours.
- Droits scolaires relus au serveur, OIDC pour l'identité, aucune autorisation provenant seulement de l'interface.
- Pas de position inventée, pas de succès avant écriture durable, pas de repli de stockage chiffré vers du clair.
- Partage automatique avec l'élève (décision du 28 septembre 2026) : trajet, observations, bilan et objectifs d'une leçon réalisée lui sont visibles sans publication ; ce que le moniteur garde privé ne lui est jamais montré. Voir `docs/implementation/decisions-2026-09-28.md`.
- App = terrain (moniteur, élève), web = bureau (administration de l'école). Un trajet se lance toujours avec un élève ; le laboratoire G0 local est retiré de l'app.
- Peu de texte à l'écran : pas de sous-titre explicatif ni de note sous les sections, un badge seulement pour l'inhabituel, une explication seulement en cas d'erreur.
- Tests métier avec vraie PostgreSQL ; tests Swift et UI sur runner Apple. Un contrôle documentaire ne qualifie pas le produit.
- Ne jamais enregistrer secrets, jetons, données de personnes ou positions dans les logs/artefacts de CI.

## Vérification et suivi

Mettre à jour `docs/implementation/STATUS.md` avec ce qui est exécuté et ce qui reste à qualifier. Aucun résultat physique GPS/batterie/VoiceOver ne peut être inventé depuis le simulateur. Dépendances verrouillées, contrat OpenAPI canonique 3.11.0.

## CI iOS

Règle de lancement approuvée par le porteur le 30 novembre 2026 ; détail et commandes dans `docs/implementation/ci-20261031.md`.

- Pendant l'écriture ou la correction d'un test UI : lancer « Refonte · iOS » avec `ui_test_suite` limité aux seules méthodes rouges, sur iPhone seul, sans `ui_ipad`.
- Ne pas relancer « Tests métier » (`unit_only`) quand le commit ne touche que `apps/ios/DrivyUITests/` (ni `Drivy/`, ni `DrivyTests/`, ni `project.yml`, ni `Package.resolved`).
- L'iPad une seule fois, avant la fusion : une passe finale iPhone + iPad (`ui_ipad=true`) sur les suites UI touchées, sur la tête finale de la PR. Elle sert de preuve avant fusion.
- Un seul run iOS par push et par branche ; annuler (`gh run cancel`) un run devenu dépassé.
- `affected=true` (changement 2 du 30 novembre 2026) : pour vérifier une branche sans choisir les suites, `gh workflow run "Refonte · iOS" --ref <branche> -f affected=true`, seul. `scripts/ios/affected_tests.py` lit le diff contre master : une suite UI modifiée la joue ; `DrivyTests/` joue les tests métier `all` ; un fichier de `Drivy/` les joue avec les suites UI qui citent ses identifiants ou ses vues ; outillage, dépendances ou doute : `all` + fumée (`LaunchTests`, `NativeNavigationTests`) ; rien si iOS n'est pas touché. Métier et UI sur un seul build et un seul simulateur iPhone. C'est une sélection : le vert ne vaut que pour les suites listées dans le résumé.
- Inchangé : la validation finale joue toujours tout, iPhone et iPad, et ne sélectionne rien.

# Passation — Epic UX médias #472 (12 novembre 2026)

Orchestration arrêtée à la demande du porteur pendant la vérification de la vague 1.
Ce fichier n'est pas committé : il est posé dans la copie principale, hors de toute branche.

## Où en est le travail

Base : `origin/master` = `950d999b`. Rien n'est fusionné, aucune issue fermée, rien de déployé.

| Lot | Issue | Branche | SHA distant | PR brouillon | Run Apple (unit_only, messaging) |
| --- | --- | --- | --- | --- | --- |
| A — photos et cartes PDF dans le fil | #473 | `tomyrms/ux-medias-473-fil` | `016c39f4b9e6958571203f4364e9179624ae4e26` | #484 | 43230205594, en cours à l'arrêt |
| B — visionneuse et lecteur PDF | #474 | `tomyrms/ux-medias-474-visionneuse` | `f8bfa0593b80379331d23fb60086324e7b3637bc` | #483 | 43228983783, en cours à l'arrêt |

Non commencés : #476 (états par média dans le fil), #475 (composeur), #477 (fluidité, accessibilité), #478 (qualification et preuves).

Worktrees des agents (conservés) :
- `.claude/worktrees/agent-a02d0e8c594352919` (lot A)
- `.claude/worktrees/agent-aaba47273a11dd059` (lot B)

## Ce qui est vérifié

- Les deux agents ont annoncé `claude-sonnet-5-5`.
- SHA locaux et distants identiques ; un commit par branche, suffixe `[skip ci]`, co-auteur Sonnet 5.5.
- PR #483 et #484 en brouillon vers master, « Refs » sans Closes.
- Diffs relus par l'orchestrateur : périmètres de fichiers respectés, protocole gelé `MessagingMediaRuntime` non modifié.

## Ce qui n'est pas vérifié

- **Aucune compilation ni aucun test Swift n'a encore de conclusion** : les deux runs étaient en cours. Lire leur résultat avant toute suite :
  `gh run view 43228983783 --repo tomyrms/Drivy` et `gh run view 43230205594 --repo tomyrms/Drivy`.
- `MatrixMessagingSealedReportRelayTests` est instable : relancer une fois avant de diagnostiquer.
- Tests UI `MessagingMediaUITests` et `MessagingReportScreensUITests` non rejoués. Risques : lot B passe l'aperçu de `.sheet` à `.fullScreenCover` ; lot A change le libellé VoiceOver (« Photo, nom » / « Document PDF, nom, taille » au lieu de « Ouvrir nom »), identifiant `messaging.media.received.open` conservé.
- Non essayé : appareil physique, gestes réels (pincement, rotation), iPad, VoiceOver, grandes tailles de texte, rendu des `#Preview`.

## Défauts relevés à la relecture, à renvoyer aux agents

Lot A :
- `scripts/ios/test_test_selection.py` n'a pas été mis à jour alors que `test-selection.sh` reçoit trois classes (`MessagingMediaBubbleGeometryTests`, `MessagingMediaThumbnailLoaderTests`, `MessagingMediaThumbnailCapabilityTests`) : le contrôle Python de la sélection va échouer.
- Chargeur de miniatures : une pièce visible repassée à `idle` (annulation, `isAuthorized` faux au dépilage, `suspend`) reste en indicateur d'attente sans nouvelle demande tant que la cellule ne réapparaît pas. À examiner.
- Le bouton de la bulle reste désactivé par le booléen global `opening` (prévu : retiré par #476).

Lot B :
- `MessagingMediaViewerState` est `Equatable` : dépend de la conformité de `MessagingPreparedMedia`, à confirmer par la compilation.
- États `loading` / `failed` de la visionneuse exposés mais non alimentés (prévu : #476). Pas de glisser-pour-fermer (choix de l'agent).

Intégration :
- Les deux branches modifient la même zone de `scripts/ios/test-selection.sh` et ajoutent chacune une section en tête de `docs/implementation/STATUS.md` : conflits simples à prévoir.

## Interfaces livrées (pour les lots suivants)

Lot A :
- `protocol MessagingMediaThumbnailProviding: Sendable { func thumbnail(for message: MessagingWireMessage) async throws -> Data }`, découvert par cast optionnel, implémenté par `MessagingMediaCoordinator`.
- `MessagingMediaThumbnailLoader` (`appear`, `prefetch`, `disappear`, `retry`, `discard`, `suspend`, `slot(for:)`, concurrence 3, 24 images en mémoire), accessible par `MessagingThreadModel.thumbnails`.
- `MessagingMediaBubbleGeometry`, `MessagingImageBubble`, `MessagingPDFCard`, `MessagingThreadMediaAttachmentView`.
- Détail : `docs/implementation/ux-medias-472-lot-a-fil.md` sur la branche.

Lot B :
- `enum MessagingMediaViewerState { loading, ready(MessagingPreparedMedia), failed(String) }`
- `MessagingMediaViewer(state:title:retry:close:)`, adaptateur `MessagingMediaPreview(media:close:)`.
- `MessagingZoomGeometry`, `MessagingImageDecoder`.
- Détail : `docs/implementation/ux-medias-472-lot-b-visionneuse.md` sur la branche.

## Suite prévue

1. Lire les deux runs ; renvoyer échecs et défauts ci-dessus aux agents (reste trois runs Apple sur quatre par agent), puis un run UI `-f ui_test_suite=MessagingMediaUITests` par branche.
2. Vague 2, sur A avec B fusionné, depuis un master revérifié : #476 (état par média, intention en attente projetée dans le fil, fin du `opening` global et de la liste près du composeur, branchement de `loading`/`failed` de la visionneuse) et #475 (composeur : miniature de la sélection, légende, retrait/remplacement, brouillon). Périmètres disjoints : #476 tient le fil et le bloc erreurs/attente du panneau, #475 tient la sélection du panneau et `MessagingThreadComposer`.
3. Vague 3 : #477 et #478 (mesures, accessibilité, tests UI adaptés, captures iPhone/iPad, documentation).

## Règles en vigueur

Agents Sonnet 5.5 en worktrees, deux ou trois à la fois ; commits additifs `[skip ci]` ; PR brouillon ; aucune fusion, fermeture d'issue ni déploiement sans ordre du porteur ; ne pas toucher aux branches `tomyrms/r08-*` ni aux PR #479, #481, #482 ; repartir d'un master à jour (la session R08 doit y fusionner).

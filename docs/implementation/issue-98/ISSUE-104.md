[Messagerie · réactivité] Actions optimistes côté client, confirmation serveur différée et reprise fiable sur réseau lent

## Demande utilisateur
La messagerie reste lente à chaque interaction lorsque le réseau ou le serveur répond lentement. Le porteur demande un **résultat visuel immédiat sur son appareil**, puis une validation serveur différée. Exemple prioritaire : ajouter/retirer une réaction sans attendre plusieurs secondes ; signaler ensuite un refus ou une absence prolongée de confirmation.

**Principe : affichage local immédiat ≠ succès serveur acquis.** Conserver les autorisations, le chiffrement, la validation serveur et des états honnêtes. Étendre le mécanisme aux interactions de messagerie pertinentes, pas seulement à un bouton. Le ralentissement Cloudflare évoqué par le porteur est un contexte, pas un diagnostic établi par ce ticket ; cette amélioration doit fonctionner quelle que soit la cause de la latence.

## Constat de code déjà vérifié lors de l'analyse précédente
Lecture statique sur `claude/98-messagerie-refonte`, commit `edcf00762932469e150fac80bfbd9d1597d0be96` :
[`apps/ios/Drivy/MessagingUI/MessagingWorkspace.swift`](https://github.com/tomyrms/Drivy/blob/edcf00762932469e150fac80bfbd9d1597d0be96/apps/ios/Drivy/MessagingUI/MessagingWorkspace.swift).

- `perform()` attend `work()`, puis appelle `loadMessages(conversationID)`.
- `toggleReaction`, `setPinned`, `vote`, `closePoll` et les suppressions utilisent ce chemin ; la présentation dépend donc de l'écriture puis de la relecture.
- `toggleReaction` déduit l'état souhaité de `message.meta.reactions` : une succession rapide d'appuis doit aussi prendre en compte les intentions locales encore en cours.
- L'envoi de messages dispose déjà d'une file protégée via `enqueue`/`MessagingOutboxCoordinator`. Les réactions, votes et autres mutations doivent réutiliser/étendre les mécanismes compatibles, pas reconstruire un deuxième moteur parallèle.

**Relever la branche, le SHA et les correctifs réellement présents au début de la réalisation.** Cette observation porte sur le commit cité, pas nécessairement sur la dernière IPA installée. Aucun temps de réponse sur appareil n'a été mesuré ici.

## 1. Expérience attendue et délais proposés
Pour une réaction : sélectionner → fermer immédiatement palette/menu → afficher la réaction et son compteur local → envoyer sans bloquer le fil → confirmer silencieusement ou corriger l'élément concerné. Réutiliser le correctif #102.

| Situation | Réponse d'interface attendue |
|---|---|
| Action admise localement | Résultat immédiat et état provisoire discret, sans attendre le réseau. |
| Confirmation serveur | Retirer l'indication provisoire, sans clignotement, saut de défilement ou rechargement intégral obligatoire. |
| Environ 5 s sans confirmation | Indication légère de synchronisation prolongée, au niveau de l'élément. |
| Environ 10 s sans confirmation | « Modification non confirmée » et action de vérification/reprise adaptée ; ne pas laisser un spinner indéfini. |
| Hors connexion connu | « En attente de connexion » immédiatement ; aucune attente artificielle de 10 s. |
| Refus explicite | Annuler uniquement la projection refusée, réconcilier l'état courant et expliquer l'échec. |
| Réponse perdue / délai dépassé | État incertain, pas refus définitif : l'opération peut avoir été enregistrée. Vérifier/réessayer sans doublon. |

**5 s / 10 s sont des seuils UX proposés à partir de la demande « 5–10 secondes », configurables et à valider dans le rendu, pas des standards des autres messageries.** Ce ne sont ni une preuve d'échec ni une consigne de renvoyer une nouvelle mutation à chaque échéance. Séparer état de l'opération et avertissement de latence. Définir une politique de reprise bornée et visible pour éviter attente éternelle et tentatives infinies.

L'affichage local n'accélère pas fictivement les autres appareils : ils reçoivent le changement après transmission effective. Aucun accusé « livré » ou « lu » inventé.

## 2. Périmètre des actions
| Action | Présentation locale | Garantie à conserver |
|---|---|---|
| Réaction ajoutée/retirée | Sélection et compteur immédiats. | Pas de double comptage à la confirmation, dernier choix préservé. |
| Message, réponse, sondage créé | Élément local dans le fil avec état en attente. | Brouillon conservé jusqu'à mise en file durable ; chiffré, envoyé, livré et lu restent distincts. |
| Vote/changement/retrait de vote | Choix personnel immédiat, effet provisoire identifié. | Totaux provisoires non présentés comme confirmés ; clôture/droits revalidés. |
| Épingle | Bandeau/état local actualisé. | Épingle partagée confirmée uniquement après acceptation. |
| Suppression pour soi/pour tous | Masquage ou tombstone local en attente après confirmation utilisateur requise. | Ne pas annoncer l'effacement chez tous avant réponse ; conserver une reprise conforme à la politique de données. |
| Sourdine/préférences | Contrôle et préférence locale actualisés. | Synchronisation serveur distincte, sans promettre l'arrêt immédiat de push déjà en transit. |
| Lecture de conversation | Projection locale des non-lus pour les messages effectivement consultés. | Borne de lecture monotone, autres discussions préservées ; intégration avec #103. |
| Retrait de membre, changement de rôle, clôture de sondage, signalement | Retour immédiat « En cours », interface utilisable. | Ne pas annoncer une révocation, clôture, distribution de clés ou remise de signalement effective avant confirmation. |

Inventorier les actions du build courant et expliquer les exceptions. Les gestes purement locaux — ouvrir un menu, copier, chercher dans les données déjà disponibles — ne doivent pas dépendre d'une validation réseau. Aucun ajout de fonctionnalités absentes ni optimisme qui accorde un nouveau droit.

## 3. Mécanisme commun de mutations
### État confirmé + intentions locales
Séparer l'état confirmé et une projection des mutations en attente. Une relecture, pagination ou notification de synchronisation ne doit ni écraser les intentions récentes, ni compter deux fois une opération confirmée. Appliquer les réponses par identité/version stable, sans remplacer aveuglément toute la conversation.

Après refus, retirer/rebaser la seule intention concernée sur l'état courant. **Ne pas restaurer un ancien snapshot global** qui effacerait les réactions des autres membres, un vote récent ou un message nouvellement reçu.

### Persistance et confidentialité
Réutiliser le stockage protégé et la file existants lorsque compatibles. Une intention doit être conservée durablement avant transmission réseau et avant toute suppression irréversible du brouillon. Un retour visuel transitoire peut commencer immédiatement ; si l'écriture locale échoue, le signaler et préserver la saisie plutôt qu'annoncer un envoi conservé.

Isoler par compte, école et conversation. Reprendre après fermeture/reconnexion selon une politique documentée. Aucun texte, clé ou contenu personnel dans logs/télémétrie ; aucune copie en clair pour accélérer l'UI. Échec de protection, clé absente ou révocation : ne jamais contourner l'E2EE. Revalider droits et contexte avant chaque envoi différé ; ne pas rejouer une action devenue interdite sous un autre compte.

### Idempotence et dernier choix
Une intention logique a un identifiant stable réutilisé lors de ses tentatives, là où le contrat supporte l'idempotence. Auditer les endpoints : une requête répétée ne doit pas créer deux messages, votes, alertes de mention ou événements de modération.

Pour réactions/épingles/votes, transmettre l'**état souhaité** lorsque le contrat le permet (`active: true/false`, choix de vote), pas une bascule aveugle réexécutée à chaque retry. Sérialiser/réconcilier les mutations concurrentes sur la même cible. Coalescer les intentions non envoyées seulement si leur sémantique le permet.

Cas indispensable : ajout d'une réaction puis retrait avant réponse. L'ancienne confirmation ne doit pas la réafficher ni remettre son compteur. **Ignorer une vieille réponse côté vue ne suffit pas** si les requêtes atteignent le serveur dans le mauvais ordre : prévoir sérialisation, versions ou correction finale adaptée au contrat. Autres messages/conversations indépendants restent utilisables.

### Reprise et erreurs
Différencier panne locale, hors connexion, refus d'autorisation, conflit de version, limitation de débit, indisponibilité et résultat inconnu après envoi. Respecter les indications de reprise serveur lorsqu'elles existent, temporisation progressive et concurrence bornée. Aucun nouveau POST aveugle après un timeout incertain.

Un succès d'écriture suivi d'un échec de relecture n'est pas une écriture refusée : conserver l'acceptation connue, réessayer la synchronisation séparément. Si le contrat ne donne pas assez d'information pour confirmer un résultat, garder l'état à réconcilier, pas un faux succès.

L'action « Réessayer » réutilise la même intention ou une intention corrigée explicitement distincte. Une annulation locale ne promet pas d'annuler une requête déjà reçue par le serveur. Erreur contextualisée et réessayable, pas un bandeau global pour chaque petit incident ni une succession d'alertes modales.

## 4. Découpage en lots de réalisation
**Lot A — Audit et socle commun.** Inventaire action/contrat/persistance/idempotence, modèles d'état, projection et réconciliation. Reprendre les corrections #100–#103 présentes ; pas de retour à une ancienne branche.

**Lot B — Réactions en priorité.** Fermeture immédiate, ajout/retrait optimistes, compteur, appels rapides et refus. Premier lot livrable avec IPA pour valider l'interaction centrale.

**Lot C — Généralisation.** Votes, épingles, suppressions, envoi/réponse/sondages, sourdine et lecture ; états spécifiques pour actions sensibles. Même mécanisme, pas de files concurrentes divergentes.

**Lot D — Recette réseau et livraison.** Vérification visuelle, tests ciblés de reprise/concurrence, nettoyage des anciennes attentes/relectures inutiles, documentation et IPA finale.

## 5. Critères d'acceptation
- [ ] Avec une réponse réseau artificiellement retardée de 5 à 15 s, une réaction s'affiche et la palette se ferme sans attendre ; écrire et défiler restent possibles.
- [ ] Confirmation sans clignotement/double comptage ; refus avec correction ciblée et explication ; réponse absente traitée comme incertaine.
- [ ] Seuils de latence perceptibles mais discrets, hors connexion explicite et aucune attente éternelle non expliquée.
- [ ] Ajout/retrait rapide, deux mutations simultanées, synchronisation intercalée et réponses inversées convergent vers le bon état, sans effacer une action plus récente.
- [ ] Serveur ayant enregistré l'action puis connexion coupée avant sa réponse : reprise sans doublon, sans seconde alerte et sans inversion de réaction.
- [ ] Échec de relecture après succès de mutation n'annule pas fictivement l'action acceptée.
- [ ] Fermeture/redémarrage, hors connexion/reprise et deux appareils conservent les intentions selon leur politique ; limites iOS explicites, aucune promesse de travail de fond garanti.
- [ ] Changement de compte/école, retrait d'accès, message supprimé et échec de chiffrement ne divulguent ni ne rejouent des données interdites.
- [ ] Lecture/sourdine intégrées à #103 sans faux lu, compteur erroné ou désactivation involontaire de la sourdine ; mention #101 sans doublon de notification.
- [ ] Chaque catégorie d'action a son état local, sa confirmation, son échec et sa reprise documentés ; actions sensibles jamais annoncées effectives prématurément.
- [ ] Captures/vidéo synthétiques des cas normal/lent/refus et mesures « geste → premier retour visuel » séparées de « geste → confirmation », sans chiffres inventés.
- [ ] Compilation et IPA correspondant au SHA livré ; contrôles exécutés et non exécutés distingués.

Préparer et exécuter les vérifications **ciblées** nécessaires (réponse après 1/5/15 s, refus, conflit, réponse perdue, reprise, changement de contexte). Pas de panne volontaire de production ni de vraies conversations dans les fixtures. Pas de campagne complète API/web/Swift/UI à chaque lot : suivre #84. Une compilation seule ne prouve pas la reprise ou le comportement sous latence.

## Coordination et limites
Rattachement #65/#70/#74/#76, suite de #98, coordination avec #101–#103 ; qualification #78/#84. Cette issue ne modifie pas les DNS/Cloudflare et ne remplace pas le diagnostic de réseau. Réutiliser DA Drivy, contrats, sécurité et stockage existants ; pas de réécriture backend par défaut. Tout contrat serveur indispensable est justifié, et tout déploiement homelab reste soumis à présentation de configuration/impacts/retour arrière puis accord du porteur.

Références techniques à relire pour l'implémentation : [Matrix Client-Server API](https://spec.matrix.org/latest/client-server-api/), [Matrix Rust SDK — send queue](https://matrix-org.github.io/matrix-rust-sdk/matrix_sdk/send_queue/index.html), [Stream Chat — offline support](https://getstream.io/chat/docs/sdk/react-native/basics/offline-support/). Références de conception, pas proposition de changer de SDK ni preuve que Drivy possède déjà leurs garanties.

**Statut initial : spécification créée à partir de la demande et de l'analyse précédente ; aucun correctif, test, build IPA ou déploiement effectué par cette création.**

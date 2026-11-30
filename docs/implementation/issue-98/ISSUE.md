## Demande et objectif
Le porteur considère que le socle fonctionnel de la messagerie est présent, mais juge son esthétique et son intégration dans Drivy très insatisfaisantes : accueil, conversations, réactions, recherche et barre de rédaction. Pour le moniteur, devoir ouvrir Agenda puis toucher une petite icône Messages n'est pas satisfaisant. Côté élève, les raccourcis dans Leçons/Progression sont utilisables, mais un accès dans la barre d'onglets est envisagé.

**Objectif : une véritable refonte UI/UX, nourrie par une recherche comparative AVANT le choix de design et l'implémentation, tout en restant immédiatement identifiable comme Drivy.** Pas une retouche de couleurs, un clone WhatsApp ou une réécriture du backend.

**Défaut à corriger indépendamment du style : les messages récents doivent apparaître en bas d'une conversation, pas en haut.** La liste des conversations reste un autre sujet : les discussions récemment actives peuvent être en tête.

Le fonctionnement annoncé par le porteur ne remplace pas la qualification de sécurité/non-régression. Réutiliser l'architecture existante et rendre visibles les défauts éventuellement découverts.

## 1. Recherche comparative approfondie — résultats et limites
À la demande réitérée du porteur, la recherche a été élargie à **huit références : WhatsApp, Messages d'Apple, Signal, Telegram, Messenger, Element X, Slack et Discord**. Il s'agit d'un benchmark orienté Drivy, pas d'un classement universel des meilleures messageries.

### Méthode et honnêteté des preuves
- Sources des éditeurs : études de design, assistance, annonces produit et visuels publiés. Les sources sont datées lorsqu'elles le permettent ; un article ancien n'est pas une capture certifiée de la dernière version.
- **Visuels d'interface effectivement ouverts et inspectés** : planche WhatsApp iOS/Android de Meta Design, capture Apple de conversation/Tapbacks, conversation Element X de sa page iOS, comparatif de navigation Slack.
- **Interactions vérifiées dans la documentation, sans session d'application exécutée** : réactions Signal, citations/réponses et nouveau design Telegram, réactions/réponses Messenger, améliorations Discord. Certaines illustrations/animations de ces sources n'ont pas pu être chargées. Elles ne sont pas présentées comme des écrans testés.
- Les annonces Telegram de janvier 2026 et Discord d'août 2026 complètent les études de design plus anciennes. Les captures App Store n'ont pas pu être exploitées de façon fiable : les fiches consultées ne constituent pas une inspection de tous leurs écrans.
- **Aucune capture runtime Drivy n'a été réalisée ici.** Il faut toujours confronter ce benchmark à la version réellement installée et produire les preuves avant/après lors de la réalisation.

### Benchmark : observation, adaptation, limite
| Application / source primaire | Ce que la recherche établit | Adaptation proposée pour Drivy | Ce qu'il ne faut pas copier |
|---|---|---|---|
| **WhatsApp** — [Meta Design, 9 mai 2024](https://www.meta.com/design-at-meta/blog/whatsapp-user-interface-update/) | Refonte fondée sur simplicité, familiarité native et couleurs neutres. La planche iOS montre une liste nom/aperçu/date, avatars, non-lus et filtres. L'article distingue le panneau d'actions iOS de la navigation Android. | Référence principale pour un accueil de conversations lisible et un composeur compact. | Vert de marque, fond dessiné, IA, statuts/communautés et disposition Android transposée telle quelle. |
| **Messages d'Apple** — [Tapbacks](https://support.apple.com/guide/iphone/react-with-tapbacks-iph018d3c336/ios) et [WWDC25 : design system](https://developer.apple.com/videos/play/wwdc2025/356/) | Réactions attachées au message et palette contextuelle ; Apple distingue contenu, navigation et actions, avec une hiérarchie fondée sur disposition/regroupement. | Base native iOS/iPadOS, menus cohérents, texte prioritaire et bon comportement des contrôles. | Copier tout le style iMessage ou rendre les bulles transparentes pour suivre une mode. |
| **Signal** — [Message Reactions, assistance](https://support.signal.org/hc/en-us/articles/360039929972-Message-Reactions) | Appui prolongé pour réagir ; agrégats sous la bulle ; sélection personnelle distinguée et détail accessible par appui. | Réactions compactes, directes et lisibles, sans sous-menu inutile ; conserver une alternative accessible. | Étendre arbitrairement les règles de réactions ou les fonctions de l'application. |
| **Telegram** — [Replies 2.0, 28 octobre 2023](https://telegram.org/blog/reply-revolution), [réactions, 30 décembre 2021](https://telegram.org/blog/reactions-spoilers-translations), [design iOS, 3 janvier 2026](https://telegram.org/blog/new-design-ai-summaries) | Citation menant au passage original ; interactions riches contextualisées. L'annonce 2026 confirme une évolution Liquid Glass et des réglages d'effets. | Réponses/citations bien intégrées, retour fiable à l'original, interactions fluides. | Options Premium, cadeaux, animations envahissantes et transparence au détriment de la lecture. |
| **Messenger** — [réactions/réponses, 27 janvier 2022](https://about.fb.com/news/2022/01/updates-to-end-to-end-encrypted-chats-messenger/), [personnalisation, 23 janvier 2023](https://about.fb.com/news/2023/01/expanding-features-for-end-to-end-encryption-on-messenger/) | Palette de réaction par appui prolongé et réponse par geste ou menu ; personnalisation documentée. | Actions proches du message, accessibilité et retour visuel rapide. | Dégradés, thèmes décoratifs, suggestions sociales et surcharge de la barre de saisie. |
| **Element X** — [présentation du design system et SwiftUI, 29 octobre 2024](https://element.io/blog/deep-dive-into-element-x/) et [page iOS avec visuel](https://element.io/apps/ios) | Usage d'un design system partagé ; capture avec auteurs, citations, heures et composeur compacts. Les interfaces de chiffrement font partie de l'expérience. | Référence complémentaire pour groupes et intégration des états de sécurité sans écran technique permanent. | Remplacer le backend/protocole ou reprendre aveuglément ses parcours de récupération. |
| **Slack** — [étude de refonte mobile](https://slack.design/articles/re-designing-slack-on-mobile/) | Les essais d'onglets sans libellés nuisaient à la compréhension et à l'accessibilité. La recherche décrit aussi les problèmes de parcours de recherche redondants. | Entrée Messages clairement nommée ; recherche au périmètre compréhensible ; priorité aux tâches fréquentes. | Toute la structure de canaux, fils, activité et administration d'un outil d'entreprise. |
| **Discord** — [retour sur la navigation, 22 mai 2024](https://discord.com/blog/refining-discords-mobile-experience-with-your-feedback), [espacement et composeur, 4 août 2026](https://discord.com/blog/improving-mobile-with-squircles-styles-and-spacing) | Discord est revenu sur la séparation serveurs/messages après les retours utilisateurs. En 2026, des actions ont quitté le composeur pour lui redonner de la place. | Vérifier les parcours plutôt que copier des onglets ; limiter les actions permanentes autour de la saisie. | Navigation communautaire complexe, identité décorative, densité et fonctions sans utilité scolaire. |

### Direction issue du benchmark — proposition, pas validation visuelle acquise
**WhatsApp pour la hiérarchie de l'accueil + Signal/Messages pour la sobriété + Telegram pour les interactions, avec les composants et couleurs Drivy.** Element X éclaire la continuité avec un chat chiffré ; Slack et Discord servent de contre-exemples et de références de navigation, pas de modèles complets.

L'inspiration doit produire des décisions concrètes : avatar/nom/aperçu/date dans la cellule ; actions de réaction près de la bulle ; saisie prioritaire sur les boutons annexes ; options et membres au bon endroit ; navigation Messages explicite. Aucun chiffre de performance, préférence utilisateur ou supériorité esthétique ne doit être inventé.

### Repères visuels consultables
Les visuels appartiennent à leurs éditeurs. Les liens pointent vers leurs sources, pas vers des maquettes Drivy. Les liens CDN peuvent évoluer.

- WhatsApp : ouvrir la planche « New iOS and Android user interface » de l'article Meta Design ci-dessus ; **iOS à gauche, Android à droite**.
- Apple : capture de la palette attachée au message dans le guide Tapbacks.
- Element X : conversation de groupe illustrée sur la page iOS.
- Slack : comparatif de barre de navigation dans l'étude de design.

<details><summary>Deux exemples visuels effectivement inspectés</summary>

**Apple — réactions dans une conversation, illustration du guide (ne pas déduire de cette image une version iOS actuelle précise).**

![Messages Apple : réaction attachée à la bulle](https://help.apple.com/assets/67104C956810595555038D9A/67104C9D2EEB5C79B1030278/en_US/e4392c4bcde5f991f0182cc58e24e658.png)

**Slack — étude de navigation mobile, visuel historique de 2023, pas une prescription de trois onglets pour Drivy.**

![Slack : comparaison des barres de navigation](https://slack.design/wp-content/uploads/sites/8/2023/10/3.png)

</details>

## 2. Base technique réellement examinée
La messagerie a été trouvée sur **`openai/65-messagerie`**, et non dans les fichiers de `master` examinés. Avant réalisation, identifier le dernier commit de l'IPA du porteur et la bonne base de travail, sans écraser les développements parallèles.

Chemins relatifs à `apps/ios/Drivy/` :

| Fichier / symbole | Constat statique vérifié |
|---|---|
| `MessagingUI/MessagingViews.swift` — `MessagingInboxView` | Une liste mélange accès au général, « Membres du général », conversations et « Contacts autorisés ». Les cellules lues montrent nom/détail et compteur, sans aperçu du dernier message ni horodatage. `DrivyAvatar` de cette cellule ne reçoit pas de photo. |
| `MessagingUI/MessagingWorkspace.swift` — `loadMessages`, `visibleMessages` | Les pages supplémentaires sont ajoutées après l'existant ; `visibleMessages` filtre sans trier. Vérifier l'ordre du contrat API : piste cohérente avec le symptôme, pas reproduction sur appareil. |
| `MessagingUI/MessagingConversationView.swift` | `List` dans `ScrollViewReader`, précédents en tête ; défilement explicite vers citation/épingle/recherche. Composeur `TextField` multiligne `.roundedBorder`, envois en attente représentés par des lignes génériques. |
| `MessagingUI/MessagingThreadViews.swift` | Bulles, réponses, sondages, épingles, reçus et réactions existent. Choix de réaction dans un sous-menu « Réagir », agrégats en capsules. |
| `SchoolUI/SchoolHomeView.swift` | Personnel : Aujourd'hui, Agenda, Élèves, Profil. Entrée Messages secondaire ; garde liée au trajet actif. |

Relire `DESIGN.md`, `docs/implementation/dark-soft-charcoal-20261011.md`, `docs/implementation/decisions-messaging-20261023.md`, #65, #66, #71, #76, #78 et #84.

## 3. Audit visuel obligatoire avant de coder la refonte
Lancer la bonne version de Drivy dans un environnement de développement avec **données synthétiques**, en réutilisant/complétant `MessagingQualificationFixture.swift`. Ne pas exporter de vraies conversations.

Capturer les parcours moniteur et élève : entrée, accueil rempli/vide, privé, général, réactions/menu, réponse citée, épingle, recherche/résultats, rédaction avec clavier et texte multiligne, sondages, membres, erreurs/hors connexion et lecture seule. Examiner aussi la cohérence des réglages de sécurité sans exposer de clé.

Comparer Messages à Agenda, Élèves et Profil de la **même version** : densité, espacements, typographie, couleurs, alignements, largeur des bulles et taille des commandes. Annoter « référence observée → problème Drivy → adaptation proposée ».

Présenter les propositions essentielles d'accueil, conversation et navigation **dans le contexte de Drivy**, avant d'étendre le style à tous les écrans. Pas de collection d'inspirations sans choix, ni de maquette générée présentée comme un écran réellement exécuté.

Produire avant/après avec mêmes données, rôle et scénario : iPhone courant et étroit, iPad portrait/paysage et fenêtre redimensionnée, clair/sombre et grands textes. Courte vidéo pour clavier/défilement si possible. Un rendu indisponible doit être marqué non observé, pas validé par lecture du Swift.

## 4. Navigation : accès Messages explicite
La précédente décision de #66 était une entrée secondaire sans suppression d'onglet. **Le retour actuel rouvre son placement.** Le « peut-être un onglet » côté élève reste une préférence à concrétiser visuellement.

Propositions de départ :
- Élève : **Leçons · Progression · Messages · Profil**.
- Moniteur/administration : évaluer **Aujourd'hui · Agenda · Élèves · Messages · Profil**. Montrer le résultat sur petite largeur ; proposer une autre entrée visible si nécessaire, pas une nouvelle petite icône cachée.

L'ordre exact est une proposition, pas une décision déjà validée. Aucun onglet existant supprimé ou remplacé arbitrairement. Ne plus imposer le détour par Agenda ; éviter ensuite les raccourcis globaux redondants partout.

Conserver le message contextuel depuis le dossier élève et les notifications vers **la même conversation**. Retour, sélection, brouillon et contexte scolaire conservés ; compteur non-lu discret et accessible, sans marquer tout l'historique lu à l'ouverture de l'onglet.

Ne pas contourner les gardes liées à la conduite, afficher un chat intrusif sur la carte ni arrêter/mettre en pause/relancer le GPS en naviguant. Rôles cumulés, changements d'école et accès retirés restent gérés.

## 5. Accueil et recherche
**Une liste de discussions, pas une page de paramètres.** Cellule avec photo autorisée/initiales, nom, aperçu court du dernier contenu accessible, date et non-lus/sourdine. Priorité visuelle : identité → aperçu → métadonnées. Pas de grandes cartes imbriquées, de coordonnées privées ou d'identifiants techniques.

Discussions récemment actives en tête ; général présent une seule fois avec son école. « Nouvelle conversation » ouvre les contacts autorisés. Membres/modération dans les informations du général, pas en lignes permanentes dans l'accueil.

Recherche intégrée et identifiable. Distinguer rechercher une conversation et rechercher du texte dans un fil, mais conserver le même langage visuel et annoncer clairement le périmètre. Pas de deux champs ambigus ou de page de filtre administrative. Effacement, annulation, aucun résultat et retour au contexte lisibles.

Prévisualisation et recherche uniquement à partir de contenu légitimement déchiffrable sur l'appareil, avec le stockage protégé existant. Repli explicite si absent ; indiquer un historique partiellement disponible. Aucun texte en clair sur le serveur ni téléchargement de toutes les conversations pour afficher la liste.

## 6. Chronologie et défilement — correction indispensable
**Inbox : conversations récentes en tête. Fil : messages anciens en haut, nouveaux en bas.**

Vérifier le contrat puis normaliser la projection selon la séquence serveur et des identifiants stables. Pas de tri reposant uniquement sur l'heure locale, de réécriture des séquences ni d'inversion indépendante de chaque page.

À l'ouverture ordinaire, rendre la fin du fil immédiatement accessible, avec le message récent près du composeur. Restaurer de façon cohérente une position de lecture ou une cible de citation/recherche/non-lu. Les anciens messages se chargent **au-dessus** sans déplacer celui qu'on lisait.

Suivre les nouveaux messages lorsque l'utilisateur est déjà en bas ; lorsqu'il lit l'historique, conserver sa position et proposer « Nouveaux messages / Revenir en bas ». Ne pas faire sauter le fil pendant déchiffrement, réaction, vote, apparition du clavier ou rotation.

Réconcilier envoi local et confirmation serveur sans doublon. Attente, échec/réessai, envoyé et lu restent distincts. Les messages en attente doivent rester intégrés au fil avec leur état, pas devenir une liste technique séparée ; réutiliser la file protégée existante.

Séparateurs de jours discrets, regroupement des messages consécutifs, auteurs utiles dans le général et heures/reçus en retrait. Distinguer émis/reçu autrement que par la couleur seule. Aucune inversion visuelle brisant l'ordre VoiceOver.

Citation/épingle/recherche : retrouver le message autorisé, charger son contexte si nécessaire, le mettre brièvement en évidence, gérer suppression/indisponibilité et retour. Télécharger un message ne signifie pas l'avoir lu.

## 7. Composeur, réactions et écrans associés
### Composeur
Champ intégré au chat, compact et multiligne à croissance bornée, bouton d'envoi distinct, actions secondaires regroupées. Prévisualisation de réponse et mentions sans empilement excessif. Respecter clavier, dictée système, zones sûres, grandes tailles de texte et iPad ; ni trou sous la saisie ni dernier message masqué.

Brouillons, annulation et réessai conservés. Donner la place au texte ; ne pas afficher de micro, trombone, appel, sticker ou média fictif pour ressembler à un concurrent. Sondage/mention uniquement selon fonctions existantes et droits ; photos/fichiers restent #97.

### Réactions et actions
Palette compacte près de la bulle sélectionnée, sans détour par plusieurs sous-menus. Agrégats visuellement rattachés au message, avec nombre et sélection personnelle lisibles ; débordement et détail des participants gérés dans les droits existants. Ajouter/retirer/reprendre un échec sans faux succès.

Appui long/geste possibles, mais alternative accessible et zones tactiles suffisantes. Réponse, copie, épingle, suppression et signalement conservent leurs permissions et confirmations. Aucun geste caché ne doit être l'unique accès VoiceOver.

### Cohérence de tout le module
Harmoniser aussi sondages, citations, épingles, détails de conversation, membres, sourdine, réglages et récupération des clés. Une belle inbox ne suffit pas si les vues secondaires restent des formulaires bruts.

## 8. DA Drivy et limites techniques
Réutiliser `DrivyTheme`, typographie, espacements, rayons, avatars, animations et styles existants. Conserver la palette claire et le sombre **Soft Charcoal** : anthracite neutre, niveaux de surface lisibles, accent maîtrisé. Pas de palette propre au chat ni de valeurs dispersées.

Une couche système de navigation peut suivre iOS, mais le contenu doit rester lisible ; pas d'effet de verre sur chaque bulle, de fond décoratif ou de dégradé emprunté. Danger réservé aux erreurs/actions destructives. Dynamic Type, contraste accru, réduction des animations/transparence et VoiceOver à traiter. Cible projet : actions principales d'au moins 44 × 44 pt malgré un visuel compact.

iPad : étudier liste + conversation à deux colonnes lorsque la largeur le permet, avec repli compact et modèle commun. Refactoriser les composants utiles puis supprimer vues/routes/états/helpers réellement devenus inutilisés après recherche de références. Pas de troisième messagerie parallèle ni suppression de composants partagés.

Préserver services, E2EE, stockage protégé, file, droits, bornes d'historique à l'arrivée/retrait/réintégration, contexte compte/école, suppressions et modération. Les nouveaux aperçus/citations/résultats suivent ces restrictions. Clé manquante ou sauvegarde échouée : état clair/actionnable, jamais un faux vide ou un repli en clair.

Périmètre **iOS/iPadOS**. Pas de nouveau client web, appel, vocal, indicateur de saisie, média, IA ou changement de protocole. Un manque réel de contrat UI doit être justifié sans refonte backend par défaut. Tout déploiement homelab nécessite configuration/impacts/retour arrière et accord explicite.

## 9. Livraison et critères d'acceptation
Petits lots cohérents : **recherche et captures → proposition de navigation/écrans → accueil et chronologie → composeur/interactions → revue visuelle et IPA**. Ne pas passer directement de cette issue à une simple recoloration.

- [ ] Base/version identifiées ; benchmark daté avec distinction observation visuelle/documentation ; rendu initial Drivy capturé.
- [ ] Navigation proposée dans le contexte de l'app puis choix consigné ; accès moniteur sans détour Agenda, préférence d'onglet élève traitée, aucune destination supprimée arbitrairement.
- [ ] Accueil avec avatars/aperçus/dates/non-lus et recherche claire ; général non dupliqué, contacts/membres dans leurs contextes.
- [ ] Messages récents en bas ; plusieurs pages, événements hors ordre, reconnexion et dates identiques sans trous/doublons.
- [ ] Ancrage préservé à la pagination, réception, clavier et déchiffrement ; nouveaux messages sans voler la lecture.
- [ ] Composeur, réactions, recherche, citations, sondages, épingles et membres cohérents et réellement fonctionnels.
- [ ] Brouillon, attente, échec/réessai, lecture seule et erreurs de protection clairement distingués, sans faux succès.
- [ ] E2EE, permissions, données, contextes, bornes d'historique et GPS préservés ; aucun ajout hors périmètre.
- [ ] Captures avant/après comparables : iPhone/iPad, clair/sombre, clavier/grands textes ; parcours et défilement réellement inspectés. Compilation seule insuffisante pour valider le résultat esthétique.
- [ ] Code mort confirmé supprimé ; composants partagés, tests et fixtures conservés/adaptés.
- [ ] IPA d'essai correspondant au commit livré, lien d'artefact et bilan honnête des vérifications.

Appliquer #84 : préparer tests ciblés (ordre, fusion des pages, ancrage, navigation, états), faire les captures/revues ciblées utiles, **sans relancer toutes les suites API/web/Swift/UI après chaque lot**. Campagne complète centralisée ; statuts `PASS / FAIL / NOT_EXECUTED / BLOCKED`, sans présenter les reports comme des succès.

## Rattachements et statut
Complète #65, #66, #71, #76 ; qualification #78/#84 ; médias séparés dans #97. Documenter les nouveaux choix de navigation sans effacer l'historique des décisions.

**État après enrichissement : recherche comparative et lecture du code effectuées ; aucune modification de code, capture runtime Drivy, compilation, IPA ni opération homelab réalisée. L'issue est une spécification à réaliser, pas une refonte déjà livrée.**

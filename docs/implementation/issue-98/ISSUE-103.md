[Messagerie · suite #98] Marquer les messages consultés comme lus et synchroniser badges et notifications iOS

## Retour utilisateur
Le porteur signale qu'ouvrir/consulter une conversation ne fait pas disparaître ses notifications. La capture de l'accueil à 18:33 montre des compteurs de non-lus ; une image seule ne prouve pas la chronologie des lectures ni le contenu du centre de notifications iOS.

**Résultat demandé : lire les nouveaux messages d'une conversation actualise son état lu, retire ses compteurs devenus obsolètes et nettoie les notifications correspondantes.** Ne pas se contenter de cacher un badge localement, ni effacer toutes les notifications à l'ouverture de l'app.

Suite de #98, liée à #70/#74 et aux mentions de #101. Corrections visuelles séparées dans #100 ; fermeture des réactions dans #102.

## Constat technique ciblé
Code examiné sur `claude/98-messagerie-refonte`, commit `75afd8b96b5e3d1bd07b0a72eb9a64e0554d0e4a` :
- `apps/ios/Drivy/MessagingUI/MessagingConversationView.swift` propose explicitement « Marquer comme lu » dans son menu, qui appelle `workspace.markRead(...)`. Les callbacks d'ouverture/chargement et de défilement examinés ne raccordent pas ce geste à la consultation automatique ; vérifier tous les appelants du build courant avant de conclure sur la cause complète.
- `MessagingWorkspace.markRead` appelle `directory.readState`, puis `mergeReadState`. Vérifier la propagation vers la projection des conversations et la gestion des réponses anciennes.
- `MessagingViews.swift` lit `item.unreadCount` dans les cellules de l'inbox : s'assurer que ce champ et tous les autres indicateurs sont actualisés par la même source de lecture, pas seulement lors d'un rechargement manuel.
- Le parcours complet de livraison/suppression des notifications système n'a pas encore été inspecté ni testé ici ; l'inventorier avant modification.

## 1. Lecture réelle et accusé cohérent
Quand une conversation autorisée est au premier plan et affiche effectivement ses derniers messages, avancer automatiquement la borne de lecture jusqu'au message présenté selon le contrat existant. Ne plus imposer « Marquer comme lu » dans le menu pour le parcours normal.

Un chargement réseau, une cellule créée hors écran, l'ouverture de l'inbox ou un simple tap sur une notification avant authentification ne suffit pas. Ouvrir une ancienne citation/un résultat de recherche ne doit pas effacer les non-lus plus récents non affichés. Une conversation masquée par une autre vue, app inactive ou accès refusé ne lit rien automatiquement. Ne pas attribuer une lecture fictive à un contenu dont l'accès/déchiffrement a échoué.

Utiliser séquences/identifiants stables et la portée compte/école/conversation. Progression monotone, requêtes coalescées : ni envoi à chaque frame, ni recul de la borne à cause d'une réponse hors ordre. Préserver la sourdine lors de l'accusé de lecture, en vérifiant la sémantique actuelle de `mutedUntil: nil` dans ce contrat.

Une panne réseau peut conserver une intention de lecture locale protégée à réconcilier, sans prétendre qu'elle est déjà confirmée par le serveur. Reprise, fermeture et changement de compte ne doivent ni perdre cette intention ni l'appliquer au mauvais contexte.

## 2. Tous les compteurs concernés
Actualiser immédiatement et de façon cohérente la ligne de conversation et les éventuels badges d'onglet/icône d'app existants. Si aucune nouveauté n'est arrivée après la borne lue, le compteur de cette conversation disparaît au retour à l'accueil, sans pull-to-refresh.

Préserver les non-lus des autres conversations/écoles et les autres catégories de notifications. Ne pas compter les propres envois comme de nouveaux messages reçus. Ne pas remplacer les règles serveur par `dernière séquence - séquence lue` si cela compte des événements non pertinents, trous ou messages non admissibles.

Un nouveau message reçu pendant la lecture doit suivre l'état réel : affiché et consulté au bas du fil → lecture actualisée ; utilisateur plus haut dans l'historique → indicateur de nouveautés conservé, pas de marquage abusif. Après lecture sur un autre appareil, réconcilier les compteurs à la synchronisation et au retour au premier plan sans réintroduire d'anciens non-lus.

## 3. Notifications iOS déjà reçues
Inventorier le routage actuel des push et leurs identifiants. Retirer seulement les notifications correspondant aux messages/mentions déjà lus dans le bon compte, la bonne école et la bonne conversation, jusqu'à la borne de lecture connue. Préserver les notifications de messages ultérieurs, autres discussions et cours collectifs.

Utiliser les API publiques de notifications et le mécanisme de badge existant. **Pas de `removeAllDeliveredNotifications()` ou de badge global mis aveuglément à zéro** comme substitut à l'état métier. La suppression d'une alerte et l'accusé de lecture serveur sont deux opérations distinctes à raccorder.

Gérer l'arrivée tardive d'un push déjà périmé et les notifications regroupées, dans les limites du système ; documenter les éventuels besoins de synchronisation/extension sans promettre une suppression distante instantanée lorsque l'app ne peut pas s'exécuter. Une lecture sur un autre appareil doit au minimum être réconciliée sur le prochain événement utilisable/retour actif.

Ne pas envoyer une seconde bannière pour un message déjà affiché et pris en compte comme lu dans la conversation active. Ne pas supprimer une alerte utile d'une autre conversation. Les préférences, sons/sourdine, réception en arrière-plan et protections liées à la conduite restent respectés.

La corrélation doit fonctionner avec des identifiants techniques autorisés, sans ajouter de texte de message, nom d'élève ou secret en clair dans les push/logs. Réutiliser les notifications de mention de #101 sans double traitement message + mention.

## Recette ciblée / critères d'acceptation
- [ ] Envoyer plusieurs messages d'un compte de test A vers B ; B ouvre la conversation et consulte la fin : compteur de cette discussion retiré au retour, sans rafraîchissement manuel, état serveur cohérent.
- [ ] Notifications livrées de cette conversation retirées ; celles d'une autre discussion et d'un cours restent présentes ; badge d'app agrégé correct s'il est utilisé.
- [ ] Ouvrir seulement l'inbox, refuser l'accès ou ouvrir un ancien message ne marque pas tous les nouveaux messages lus.
- [ ] Nouveau message pendant lecture, consultation en haut, push retardé, double callback et réponses hors ordre ne perdent ni ne ressuscitent des non-lus.
- [ ] Lecture manuelle et automatique ne désactivent pas la sourdine ; propres envois non comptés comme messages reçus.
- [ ] Hors connexion/reprise, deux appareils, changement d'école/compte et révocation isolés correctement.
- [ ] Tests ciblés de borne/compteurs/filtrage des notifications et essai iPhone avec push réel ; distinguer simulation et preuve de réception/suppression physique.

Livrer par petit lot avec compilation/IPA et preuves ciblées, sans campagne complète répétée (#84). Ne pas réécrire la messagerie ni changer ses règles de confidentialité. Toute modification backend, contrat ou déploiement homelab indispensable est expliquée et soumise à accord avant déploiement.

**À la création : signalement documenté et code ciblé lu ; aucun correctif, aucun message de test ni déploiement réalisé.**

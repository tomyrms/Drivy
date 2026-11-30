[Messagerie · suite #98] Mentions directement dans le texte avec @, suggestions filtrées et notification ciblée

## Décision explicite du porteur
Les mentions ne doivent **pas** être une option « Mentionner » à côté de « Sondage » dans le menu +. Le parcours demandé est celui d'une mention dans le message :
1. Taper `@` dans la zone de rédaction fait apparaître les participants autorisés, triés alphabétiquement.
2. Taper `@D` filtre immédiatement les personnes dont le nom/prénom commence par D ; le filtre se précise pendant la saisie.
3. Toucher une personne insère sa mention dans le texte, à l'emplacement du curseur, sans fermer le clavier ni changer d'écran.
4. Après envoi accepté, le destinataire reçoit une alerte de mention, par exemple « Quelqu'un vous a mentionné ». Une variante avec le nom de l'auteur n'est acceptable que si la confidentialité existante le permet.

Cette clarification remplace l'approche de mentions choisies dans une feuille séparée. Rattachement : #65, #72, #74 et suite de #98. Pas de nouvelle messagerie ni de nouveau protocole.

## Constat technique vérifié
`claude/98-messagerie-refonte`, commit `75afd8b96b5e3d1bd07b0a72eb9a64e0554d0e4a`, fichier `apps/ios/Drivy/MessagingUI/MessagingConversationView.swift` :
- `Menu` du composeur : boutons Sondage et Mentionner ; `showMentionPicker` ouvre une feuille.
- `mentionPicker` remplit `selectedMentions`, avec une limite de 8 dans la version lue ; les sélections deviennent des capsules séparées au-dessus de la saisie.
- `send` envoie les identifiants issus de cette liste, indépendamment de leur présence dans le texte.
- La sauvegarde du brouillon lue est textuelle. Auditer le stockage et le format chiffré avant d'ajouter les références/ranges de mentions.

Lecture statique, pas de test fonctionnel effectué ; vérifier le build courant avant réalisation.

## Comportement attendu
### Suggestions dans le composeur
Détecter la mention en cours **au curseur**, au début ou au milieu du texte, pas seulement via un suffixe global. Afficher une liste compacte ancrée au-dessus de la rédaction avec nom et photo autorisée/initiales. Filtre de préfixe insensible à la casse et aux accents sur les noms pertinents, tri alphabétique localisé, état « Aucun participant trouvé ». Définir clairement le comportement des noms composés.

Ne proposer que les membres que l'utilisateur peut mentionner dans cette conversation et cette école : pas un annuaire global, pas uniquement ses contacts privés si le général contient d'autres participants autorisés. Ne pas changer les droits de messagerie privée. Pas de mention collective @everyone ajoutée.

La sélection remplace uniquement `@` et sa recherche active, insère un élément de mention associé à l'identifiant stable, puis permet de continuer la phrase. Conserver le texte autour, la sélection et le focus. Le nom affiché ne doit pas identifier la personne à lui seul : homonymes et renommages ne doivent pas rediriger la mention.

### Cohérence texte / données
Conserver une représentation structurée des mentions et leurs positions dans le contenu chiffré, ou réutiliser une représentation équivalente existante. Vérifier la compatibilité des clients et utiliser le stockage de brouillon protégé. Aucune copie en clair destinée à simplifier l'autocomplétion.

Supprimer/éditer une mention dans le texte doit actualiser ses métadonnées : pas de destinataire fantôme après effacement. Une mention répétée du même membre ne génère pas plusieurs alertes. Ne pas convertir une adresse e-mail, un texte collé ambigu ou un nom non résolu en mention par simple recherche de chaîne.

Préserver Unicode, saisie composée, retour arrière, couper/coller, sélection au milieu du texte, annulation/rétablissement et restauration du brouillon. Conserver les limites existantes, avec explication si elles sont atteintes ; ne pas modifier arbitrairement la limite de mentions côté serveur.

Le rendu reçu distingue discrètement les mentions avec les tokens Drivy, sans écran supplémentaire. Révocation, départ du groupe et lecture seule restent contrôlés au moment de l'envoi. Une ancienne réponse de suggestions ne doit pas polluer un autre compte/école/conversation.

### Notification réellement raccordée
Auditer et réutiliser la chaîne actuelle d'événements/notifications : une mention ne se résume pas à colorer un nom. Dédupliquer message ordinaire + mention selon la politique existante ; distinguer confirmation d'envoi, événement, remise APNs et affichage sur appareil.

Choisir par défaut **« Quelqu'un vous a mentionné »**, compatible avec un push générique. Ne pas mettre le contenu du message, une clé ou une donnée personnelle supplémentaire dans la charge push. Le nom de l'auteur, s'il est affiché, doit venir d'un mécanisme autorisé respectant la confidentialité, pas d'une nouvelle fuite ajoutée pour copier une autre application.

Respecter préférences, autorisation système, sourdine/mentions et retrait d'accès. Le clic ouvre le bon message dans la bonne conversation après authentification/revalidation. L'alerte spécifique de mention vise le membre sélectionné ; les notifications ordinaires du groupe suivent leurs règles, sans transformer toute la conversation en destinataire de mention.

Retirer l'ancien bouton Mentionner, feuille et états devenus inutiles après raccordement. Ne conserver aucun système parallèle de destinataires invisible dans le texte.

## Critères d'acceptation ciblés
- [ ] `@` propose les membres autorisés ; `@D`, accents/casse et recherche vide filtrent correctement, sans changement d'écran.
- [ ] Sélection, plusieurs mentions, suppression, modification au milieu, collage et restauration de brouillon conservent les bons identifiants et le texte.
- [ ] Les adresses e-mail et noms non résolus ne notifient personne ; homonymes, membre retiré et changement d'école sont sûrs.
- [ ] La mention parvient au destinataire avec le message et produit l'alerte attendue selon ses préférences, sans doublon ni contenu en clair exporté.
- [ ] Ouverture de l'alerte vers la bonne conversation ; test réel entre deux comptes/appareils documenté, sinon NOT_EXECUTED (une compilation ne prouve pas la livraison push).
- [ ] Capture du panneau de suggestions clair/sombre, clavier ouvert, iPhone/iPad, grandes tailles de texte et VoiceOver ; aucune régression du sondage/réponse citée.

Travailler par petit lot, vérifications ciblées puis IPA (#84), sans relancer toutes les suites. Tout besoin de contrat/backend ou déploiement homelab est expliqué et soumis à accord avant déploiement.

**Statut initial : besoin précisé et code lu ; aucune modification ni notification de test envoyée.**

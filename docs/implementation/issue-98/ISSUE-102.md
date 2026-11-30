[Messagerie · suite #98] Fermer automatiquement la palette et le menu après le choix d'une réaction

## Retour utilisateur
Après un appui prolongé sur un message, le porteur choisit une réaction mais la palette/le menu et l'aperçu du message restent ouverts. Il doit les fermer manuellement. **Comportement demandé : une sélection de réaction ferme immédiatement l'interface contextuelle et rend la conversation utilisable.**

Ce comportement est rapporté par le porteur ; aucune vidéo de la sélection ni reproduction sur appareil n'a été effectuée ici. Ne pas confondre avec le détail des personnes ayant réagi ou avec un survol de pointeur iPad.

## Code examiné
Branche `claude/98-messagerie-refonte`, commit `75afd8b96b5e3d1bd07b0a72eb9a64e0554d0e4a`.
`apps/ios/Drivy/MessagingUI/MessagingThreadViews.swift`, `MessagingBubble` :
- `.contextMenu` sur la bulle ; réactions rapides dans `ControlGroup` avec `.controlGroupStyle(.palette)`.
- Chaque bouton lance `Task { await workspace.toggleReaction(...) }` ; aucune politique explicite de fermeture n'apparaît dans ce bloc lu.
- Autre entrée d'accessibilité : `showReactionPicker` et `.confirmationDialog("Réagir", ...)`.

Piste à vérifier avec le SDK et le rendu iOS : politique publique de fermeture des actions de menu/palette (`menuActionDismissBehavior`), ou état de présentation si la dernière version utilise une palette personnalisée. Ne pas contourner par une API privée, simuler un tap extérieur ou recréer arbitrairement la conversation.

## Résultat attendu
- Dès le choix d'une réaction, fermer la palette **et** son menu/aperçu contextuel, sans nécessiter un second geste et sans attendre la latence réseau.
- Ajouter, remplacer ou retirer une réaction suit le même comportement. Une pression produit une seule intention, pas deux bascules dues à des événements doublés.
- Conserver défilement, brouillon, focus/clavier selon leur état avant ouverture et identité du message sélectionné. Aucun saut vers le bas ni rechargement global pour masquer le menu.
- La fermeture du menu ne vaut pas succès serveur. Conserver les états en attente/confirmé/échec existants ; un échec laisse un retour compréhensible et une reprise dans la conversation, sans réouvrir de force la palette.
- Une fermeture par annulation/toucher à l'extérieur ne réagit à rien. Retrait de droits ou suppression du message pendant l'interaction reste géré.
- Même comportement pour le parcours accessible, iPhone et iPad ; ne pas retirer les autres actions Copier/Répondre/Épingler/Signaler/Supprimer.

## Recette ciblée
- [ ] Ouvrir le menu, choisir une réaction : fermeture automatique du menu et de l'aperçu, une seule mutation.
- [ ] Refaire avec réaction déjà présente, retrait, changement, double appui et annulation sans sélection.
- [ ] Réseau lent/hors connexion/refus serveur : menu fermé, résultat honnête et action réessayable, aucun doublon.
- [ ] Brouillon/clavier et position de lecture préservés ; contrôle VoiceOver et iPad.
- [ ] Courte capture vidéo synthétique avant/après ou preuves équivalentes, commit et IPA du correctif.

Petit correctif autonome de #98/#76. Vérifications ciblées puis compilation/IPA, sans campagne globale (#84). Aucun changement de protocole, backend ou homelab prévu.

**À la création : ticket uniquement ; aucun code modifié ni test exécuté.**

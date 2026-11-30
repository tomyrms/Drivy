[Messagerie · suite #98] Corriger les fonds noirs, raccorder les photos de profil et vérifier les bords du clavier

## Retour utilisateur et preuves
Après la première réalisation de #98, le porteur fournit deux captures iPhone en thème sombre : `IMG_1155.png` (accueil Messages, 18:33) et `IMG_1153.jpeg` (Général, clavier ouvert, 18:32).
- Le bloc des conversations est noir alors que l'en-tête et le reste de l'écran sont anthracite : rupture visuelle manifeste avec Soft Charcoal.
- Les conversations privées montrent des initiales au lieu des photos attendues. La capture ne prouve pas à elle seule qu'une photo existe pour chaque compte.
- Des zones noires sont visibles autour des bords arrondis du clavier. Déterminer ce qui appartient au fond de l'app et ce qui relève du rendu système, sans déclarer un bug iOS sur cette seule image.

Les captures ont été vues dans la conversation, mais **ne sont pas jointes à GitHub**. Ne pas publier les noms ou conversations réels pour les reproduire ; utiliser des données synthétiques.

## Base technique vérifiée
Lecture sur `claude/98-messagerie-refonte`, commit `75afd8b96b5e3d1bd07b0a72eb9a64e0554d0e4a`. Vérifier le SHA du build installé avant correction ; ne pas repartir d'une version antérieure à la refonte.
- `apps/ios/Drivy/MessagingUI/MessagingViews.swift` : les cellules de conversations passent explicitement **`photo: nil`** à `MessagingInboxRow`. Leur photo ne peut donc pas être rendue par ce chemin, même si elle existe ailleurs.
- Même fichier : `.scrollContentBackground(.hidden)` et `.background(DrivyTheme.surface)` pour la liste, mais `.listRowBackground(...)` donne `nil` hors sélection iPad. Piste de fond natif de cellule à vérifier dans le rendu réel ; pas une causalité déjà testée.
- `MessagingConversationView.swift` : fond `DrivyTheme.canvas`, composeur en `.safeAreaInset(edge: .bottom)` avec `.background(.bar)`. Examiner la chaîne de conteneurs et les zones sûres ; aucune cause du contour noir du clavier n'est encore démontrée.

## Corrections attendues
### 1. Surfaces cohérentes
Utiliser les fonds sémantiques Drivy pour la liste, ses cellules, les états vides/erreur, la recherche, les menus et les contacts. En sombre : continuité anthracite, pas de rectangle noir involontaire. En clair : conserver le thème existant. Ne pas modifier globalement toutes les listes via une apparence UIKit pour corriger le seul chat. Préserver contraste, sélection iPad et séparateurs discrets.

### 2. Photos réellement raccordées
Résoudre l'interlocuteur par identifiant stable, jamais par son nom ou par une correspondance d'initiales. Réutiliser le chargeur de photos autorisées existant et alimenter la cellule avec les données reçues. Vérifier aussi le sélecteur de contacts, les membres et les suggestions de mentions lorsqu'ils montrent un avatar.

Initiales uniquement comme repli : photo absente, chargement ou échec. Le général conserve son pictogramme de groupe si aucune image de groupe n'existe ; ne pas y afficher la photo du dernier auteur. Remplacement/suppression d'une photo, reconnexion et changement de compte/école doivent invalider correctement le cache. Pas de nouvelle URL publique ni d'élargissement de droits pour résoudre l'affichage ; lectures bornées et coalescées, sans requête répétée à chaque rendu.

### 3. Clavier et zone de saisie
Reproduire sur le même environnement iOS que la capture, relever version/appareil, ouvrir/fermer et faire défiler avec le clavier affiché. Vérifier le fond des zones contrôlées par Drivy derrière le clavier, les insets et la barre d'onglets sous-jacente. Corriger les trous/ruptures appartenant à l'app sans dessiner un clavier maison, supprimer ses arrondis natifs, employer des API privées ou recouvrir les touches.

Comparer au clavier système dans un écran de référence sur le même appareil si nécessaire. Si un contour est intrinsèque au système, le documenter avec preuve plutôt que promettre de le supprimer. Préserver curseur, saisie multiligne, dernier message visible et comportement iPad/clavier matériel.

## Recette ciblée
- [ ] Accueil Messages clair/sombre : cellules, fond vide et recherche cohérents, y compris iPad sélectionné/non sélectionné.
- [ ] Photo existante visible ; absence, erreur, remplacement et suppression donnent le bon repli ; pas de photo d'un autre compte/école.
- [ ] Clavier ouvert/fermé et fermeture interactive : pas de zone noire involontaire appartenant à Drivy, pas de message ni de commande masqués.
- [ ] Captures avant/après avec mêmes données synthétiques, grands textes et contraste accru vérifiés sur les vues touchées.
- [ ] Aucun changement d'E2EE, de droits, de chronologie, de navigation validée ou de backend par simple commodité.

Petit lot de finition de #98, pas nouvelle refonte. Vérifications locales/visuelles ciblées puis compilation et IPA ; pas de campagne globale à chaque correction (#84). Tout déploiement homelab éventuellement nécessaire exige configuration/impacts et accord préalable.

**À la création : captures utilisateur examinées et code lu ; aucun correctif commité, aucun build ni déploiement exécuté.**

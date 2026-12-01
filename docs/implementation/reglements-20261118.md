# R01-T06 — Règlements manuels et soldes par école (#458)

Branche `tomyrms/r01-t06-reglements`, issue de la tête de `tomyrms/r01-t05-factures`. Rien n'a été poussé, fusionné ni déployé.
Règle du porteur du 13 novembre : aucun test n'est exécuté avant la fin de l'épic R01.

## Périmètre

- Saisie par un opérateur d'un règlement reçu hors de Drivy : virement, espèces ou autre.
- Affectation à une ou plusieurs factures émises de la même école, libération, annulation et correction.
- Régularisation explicite du reste d'un règlement.
- Soldes, retard et dette par école, calculés à un seul endroit.
- Hors périmètre : prestataire d'encaissement, relances, PDF et QR-facture (#459), vue de l'école (#460), suspension en pause (#461).

## Unités et dates

- Montants : entiers en centimes de CHF, de 1 à 100 000 000. Une autre devise est refusée, sans conversion.
- La date de réception est un jour civil Europe/Zurich, jamais après aujourd'hui.

## Modèle

Migration `20261118_platform_payments.sql`. Aucune donnée n'est créée.

- `platform_payment` : le règlement reçu, son auteur, son état (`RECORDED`, `VOIDED`) et le lien vers l'original qu'il corrige.
- `platform_payment_allocation` : une part d'un règlement sur une facture, `ACTIVE` ou `RELEASED`, avec auteur, date et cause de la libération.
- `platform_payment_regularization` : une part du reste d'un règlement, de nature `REFUND_RECORDED` ou `OTHER`, avec un motif obligatoire.
- RLS forcée sur les trois tables, aucune suppression. Les écritures passent par des fonctions `SECURITY DEFINER` dont l'acteur est l'opérateur relu en base.
- Des gardes refusent toute réécriture d'un montant, d'une affectation ou d'une régularisation : on libère, on annule ou on corrige, et l'original reste lisible.

## Calcul unique

- `platform_payment_available` : montant moins affectations actives moins régularisations actives.
- `platform_invoice_settlement(facture, jour)` : `PAID`, `PARTIAL`, `UNPAID` ou `CREDITED`, montant réglé, avoir, solde et retard. Le solde vaut 0 pour une facture créditée, sinon total moins affectations actives.
- `platform_client_debt(école, jour)` : solde ouvert, montant et nombre de factures en retard, plus ancienne échéance due, reste non affecté.
- La fiche, la liste des factures et son filtre utilisent ces fonctions. L'écran n'en recalcule aucune. #460 et #461 devront les réutiliser.

## Règles des commandes

Toutes les commandes partent sous la version de facturation de la fiche (If-Match) avec une clé d'idempotence, et rendent la facturation relue. Elles prennent le verrou de l'école.

- Saisir (`POST .../payments`) :
  - sans affectation, avec répartition automatique sur les échéances les plus anciennes, ou avec des montants par facture ;
  - un trop-perçu reste « non affecté » sur le règlement ;
  - même montant pour la même école, à trois jours près ou avec la même référence : refus `PAYMENT_POSSIBLE_DUPLICATE` tant que l'opérateur ne confirme pas.
- Affecter : seulement une facture émise de la même école, dans la limite du reste du règlement et du solde de la facture.
- Libérer : motif obligatoire, l'affectation reste dans l'historique.
- Annuler : motif et confirmation. Les affectations sont libérées dans la même transaction. Refus si une régularisation est active.
- Corriger : l'original passe en `VOIDED` (cause `CORRECTED`) et garde son auteur. Un nouveau règlement reprend ses factures dans l'ordre, jusqu'à son montant et au solde de chacune. Refus si rien ne change ou si une régularisation est active.
- Régulariser : seulement sur le reste disponible. Drivy enregistre ce que l'opérateur déclare avoir fait. Il n'exécute et n'annonce aucun remboursement.
- Un avoir est refusé tant que des règlements sont affectés à la facture (`INVOICE_PAID`) : il faut d'abord les libérer.
- Un téléchargement, un QR ou une déclaration de l'école n'a aucune route vers ces commandes.

## Lecture

- `GET /v1/platform/clients/:id/billing` ajoute `debt`, `payments`, et pour chaque facture `settlement` et `allocations`.
- `GET /v1/platform/invoices` accepte le filtre `settlement`.
- Contrat `apps/api/contracts/platform-billing.json` régénéré. L'OpenAPI canonique 3.11.0 n'est pas modifié.

## Web

- Relais : liste fermée des sept commandes, schémas de réponse complets, identifiants mis en minuscules.
- Fiche de l'école : solde ouvert, retard, reste non affecté, rubrique « Règlements » et historique des règlements annulés ou corrigés.
- Boîtes : saisie, détail, affectation, libération, annulation, correction, régularisation et annulation de régularisation. Chacune relit le règlement dans la facturation à jour.
- Doublon probable : la confirmation est un bouton distinct, hors du pied de page, pour qu'un double clic sur « Enregistrer » ne la déclenche pas.
- Onglet Factures : état de règlement dans chaque ligne et filtre « Règlement ».
- Une écriture n'est affichée qu'après la réponse du serveur. Une réponse perdue se rejoue avec la même clé.

## Limites

- Aucun encaissement réel, aucun rapprochement bancaire.
- Un trop-perçu non affecté ne réduit pas la dette de lui-même : l'opérateur l'affecte ou le régularise.
- La régularisation ne porte que sur le reste d'un règlement.
- La correction reprend les affectations par `created_at, id` : entre deux affectations du même instant, l'ordre suit l'identifiant et n'a pas de sens métier.
- La suspension (#461) appelle `platform_client_debt` sous `platform_client_lock` : un règlement concurrent est vu ou attendu (qualifié le 1er décembre, voir plus bas).
- Une annulation ou une libération qui remet une facture en retard ne rouvre pas aussitôt ses alertes : le passage planifié suivant les rouvre.

## Tests écrits le 22 novembre

- `apps/api/test/platform-payments-model.test.ts` : bornes des saisies et projections.
- `apps/api/test/platform-billing-model.test.ts` : adapté au calcul de règlement.
- `apps/api/test/platform-billing.integration.test.ts` : bloc « Règlements (R01-T06, #458) » sur PostgreSQL. Ce fichier corrige aussi trois erreurs du test T05 lui-même, qui n'avait jamais tourné (réponse lue comme une facture, deux fiches pour une même école, enveloppe inutilisée).
- Aucun test web n'a été écrit pour cette tâche.

Contrôles exécutés le 22 novembre 2026 : `tsc` de l'API, `tsc` du client, des vérifications et du serveur web, `vite build`, génération du contrat (sans écart). L'interface n'a pas été ouverte dans un navigateur.

## Qualification du 1er décembre 2026 (#458)

Branche `tomyrms/drivy-458-reglements`, issue de `master` (fb152da9, après #457). Rien n'est déployé, aucune facturation réelle n'est activée, aucun e-mail n'est envoyé.

### Écart corrigé

Migration `20261201_platform_payment_settlement_alerts.sql`.

- Avant : un règlement qui soldait la dette levait la suspension dans sa transaction. Les alertes « nouveau retard », « suspension prévue » et « remise en échec » de la facture soldée restaient pourtant ouvertes jusqu'au passage planifié suivant.
- Après : le déclencheur `platform_dunning_on_settlement`, sur une affectation active ou un avoir émis, lève la suspension puis appelle `platform_settlement_close_alerts`. Cette fonction ferme sous le verrou de la fiche, comme obsolètes, les alertes ouvertes de ces trois genres dont la facture n'est plus en retard.
- C'est un sous-ensemble strict de ce que ferme le passage planifié, et une alerte déjà traitée par un opérateur reste close. Le contre-test est fait : sans la migration, deux des nouveaux tests échouent.
- Cette migration remplace le déclencheur de `20261121_platform_dunning_suspension.sql`. Les tests qui montent la base par étapes la diffèrent donc avec elle : `course-upgrade` et l'option `deferCourseMigrations` du harnais.

### Preuves par critère

| Critère | Preuve (PostgreSQL 17 réelle) |
| --- | --- |
| Total, partiel, trop-perçu : soldes exacts et explicables | `platform-billing` « règlements : soldes » : partiel, total puis trop-perçu ; le retard ne porte que sur le reste dû |
| Ni autre école, ni au-delà du disponible | `platform-billing` « règlements : affectations refusées » : autre école, au-delà du reste ou du solde, brouillon ; un refus n'écrit rien |
| Double clic, réseau interrompu, deux opérateurs | `platform-billing` « qualification #458 » : même opération envoyée deux fois au même instant (un règlement, une affectation, une entrée de journal) ; réponse perdue rejouée sous l'ancienne version après un autre règlement (même reçu) ; même clé avec un autre montant refusée ; deux opérateurs à jour sur le même virement : `PAYMENT_POSSIBLE_DUPLICATE`. Déjà prouvé : deux opérateurs sur la même version, un seul passe. Web (`platform-payments-web.test.tsx`) : la clé survit à une réponse perdue et se libère après un succès ou un refus ; le relais exige clé et version pour les sept commandes. |
| Corriger recalcule solde et retard, sans effacer | `platform-billing` « une correction recalcule solde et retard sans effacer l'auteur ni l'original » ; gardes contre toute réécriture ou suppression |
| Téléchargement, QR, déclaration de l'école ne règlent rien | `platform-billing` « qualification #458 » : PDF à QR généré, téléchargé par l'opérateur et par l'école, envoi accepté (transport de recette), demande de régularisation de l'école acceptée ; la facture reste `UNPAID` et aucune ligne de règlement n'existe ; l'école reçoit 403 sur la route des règlements, et la base refuse `platform_payment_record` sans opérateur |
| Dette soldée : pas de suspension tardive ; motif levé inactif | `platform-dunning` « règlements et suspension (#458) » : alertes closes dès le règlement, passages tardifs sans suspension ; règlement et passage simultanés dans les deux ordres (le passage attend le verrou, ou le règlement attend le passage puis lève la suspension) |
| Tableau de bord et espace école : mêmes calculs | `platform-dunning` « console, espace de l'école et tableau de bord » : à chaque étape (partiel, ventilation, correction, affectation, solde), mêmes dette, factures, soldes, encaissé et règlements dans les trois vues |

### Exécuté le 1er décembre 2026 sur le poste

PostgreSQL 17 en conteneur et Node 26 (le poste n'a pas Node 24).

- Suites facturation, relances, abonnement de l'école et tableau de bord : 108 sur 108, cinq passes de suite.
- Suite API complète : 1 544 réussites, 7 ignorés, 6 échecs d'environnement :
  - deux tests SMTP de `g1c` attendent un Mailpit ;
  - quatre tests de `example-data-provisioning` attendent `psql` ;
  - `course-worker-process` exige Node 24 et ne s'exécute pas.
  La CI fournit ces trois outils.
- Typage et build de l'API.
- Web : typage, build et suite complète (1 144 réussites). Seul `pending-recovery-106` échoue, faute de `playwright-core` à la racine du worktree.

L'interface n'a pas été ouverte dans un navigateur.

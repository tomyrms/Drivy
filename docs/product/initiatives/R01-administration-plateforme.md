# R01 — Administration de la plateforme Drivy

[← Roadmap produit](../ROADMAP.md)

| Maturité | Horizon | Suivi |
| --- | --- | --- |
| En développement | Mise en service à décider | [Epic #452](https://github.com/tomyrms/Drivy/issues/452) |

## Décision du 11 novembre 2026

Le porteur a précisé son besoin et autorisé la création de l’epic et de ses sous-tâches. Le suivi est désormais [#452](https://github.com/tomyrms/Drivy/issues/452). Le cadrage couvre R01 et les parties de [R03](R03-modules-et-offres.md) et [R04](R04-facturation-saas.md) nécessaires à une gestion commerciale utilisable.

## Périmètre retenu

- Deux opérateurs au démarrage, mêmes droits commerciaux complets, puis invitation/révocation d’autres opérateurs.
- Génération et **copie d’un code** transmis manuellement, notamment par WhatsApp. Le responsable installe l’app, saisit ce code, s’authentifie et crée lui-même son école.
- Réutilisation de l’ouverture et de la préparation existantes : création iPhone/iPad, continuité explicite et reprenable vers la préparation web.
- Portefeuille d’écoles, fiches clientes, contacts/responsables, suivi de préparation et historique commercial.
- Offres/modules attribués par école, avec droits contrôlés côté serveur et cohérents entre clients.
- Montant initial unique puis abonnement mensuel ; tarifs particuliers et remises par école.
- Essais de durée configurable, prolongeables ou terminables par l’opérateur.
- Factures PDF avec QR suisse, envoi et consultation par l’école ; confirmation **manuelle** des règlements, paiements partiels et corrections traçables.
- Espace école : offre, modules, échéances, documents et demandes de changement/résiliation. La résiliation requiert une confirmation opérateur et une date d’effet visible.
- Alertes, relances et suspension pour impayé selon une règle configurable, puis reprise après régularisation.
- Tableau de bord et actions à traiter : facturé, encaissé, dû et revenu mensuel contractuel distincts.

## Paramètres et précisions

Portail prévu en français, responsive et en CHF. Montants, durées d’essai, remises, échéances, rappels et coordonnées de facturation restent configurables ; aucun tarif réel ni IBAN n’est fixé dans ces documents.

L’epic propose deux mois calendaires depuis l’échéance de la plus ancienne somme encore due avant suspension, avec réglage et exceptions par école. Un essai expiré ne crée pas automatiquement un abonnement payant ou une dette. Les changements de conditions sont proposés à la prochaine période mensuelle, sans prorata automatique ; les exceptions sont explicites.

Les conditions et factures émises sont historisées. La facturation pendant suspension est un choix explicite avant activation des traitements. Les écoles pilotes existantes ne reçoivent aucune dette, facture rétroactive ou restriction par défaut.

## Limites conservées

L’administration commerciale ne donne pas accès aux élèves, trajets, notes ou messages. L’assistance reste [R02](R02-assistance-autorisee.md). Les paiements des élèves restent [R10](R10-gestion-financiere-cours-lecons.md) ; ils ne constituent pas le revenu de Drivy.

Désactivation, fin d’essai et suspension ne suppriment pas l’historique et préservent la finalisation sûre d’une leçon engagée. L’accès aux factures et au contact Drivy reste disponible selon une autorisation commerciale adaptée.

Le paiement automatique, le site vitrine et les extensions d’offres non retenues restent distincts.

## État au 4 décembre 2026

Les lots [#453 à #462](https://github.com/tomyrms/Drivy/issues/452) sont fusionnés sur [master `45e28c67`](https://github.com/tomyrms/Drivy/commit/45e28c67d868339b921afa51e242def5f551dfa7). Les huit parcours de la [fiche de mise en service](../../implementation/mise-en-service-r01-20261123.md) sont `PASS` sur le code de [`372f4ea5`](https://github.com/tomyrms/Drivy/commit/372f4ea569348e311d351a9f52c1afef250aa4ab). La [PR #519](https://github.com/tomyrms/Drivy/pull/519) consigne les preuves par critère et le relevé homelab. La fiche contient la recette courte et les paramètres privés à fournir.

Aucun traitement facturant n’est activé pour une vraie école et le homelab n’a pas de SMTP. La mise en service se fait étape par étape avec l’accord du porteur, selon la [procédure R01](../../implementation/mise-en-service-r01-20261123.md).

Lots, dépendances et critères de clôture : [l’epic #452](https://github.com/tomyrms/Drivy/issues/452), sans copie ici. Preuves : issues, PR et [STATUS.md](../../implementation/STATUS.md).

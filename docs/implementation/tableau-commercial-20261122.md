# Tableau de bord commercial (R01-T10, #462)

Lecture seule de la console plateforme, ouverte par défaut. `GET /v1/platform/dashboard?from&to` appelle `drivy.platform_commercial_dashboard`, sans nouvelle table ni écriture. La fonction relit l'opérateur (`platform_current_operator_required`) et réutilise les calculs livrés par T03 à T09 : droits (`platform_client_entitlement_core`), règlement des factures, dette (`platform_client_debt`), facture mensuelle (`platform_invoice_compute`) et alertes de relance. Les totaux viennent donc des mêmes sources que la fiche d'une école et sa facturation.

Deux migrations : `20261122_platform_commercial_dashboard.sql` (première écriture) et `20261203_platform_commercial_dashboard_definitions.sql` (alignement sur T05 à T09, décrit ci-dessous).

## Définitions de chaque compteur

| Indicateur | Définition |
| --- | --- |
| Situation | État commercial exclusif, dans cet ordre : résiliée, archivée, suspendue, essai terminé, essai, active, préparation. L'état métier de l'école (`preparation`) reste un champ distinct. |
| Facturé, avoirs | Documents émis dont la date d'émission est dans la période. |
| Encaissé | Règlements enregistrés (`RECORDED`) reçus dans la période. Un règlement annulé n'est pas compté. |
| Régularisé | Régularisations actives créées dans la période, au jour de Zurich. |
| Restant dû | Somme des soldes de règlement des factures émises, au jour même, indépendante de la période. C'est `debt.outstanding` de la fiche. |
| En retard | Part du restant dû dont l'échéance est passée (`debt.overdueAmount`). |
| Revenu mensuel | Montant net de la facture mensuelle que la base préparerait pour la période en cours (`platform_invoice_compute`, mensualité moins remise récurrente). Écoles payantes seulement. **Les frais initiaux n'y entrent jamais**, ni les encaissements. |
| Offert (`FREE`) | Mensualité nette nulle : mensualité à zéro ou remise totale. Ni payante, ni manquante : dénombrée à part, jamais additionnée. |
| En pause (`PAUSED`) | Suspension avec facturation en pause : la période n'a pas de facture. Dénombrée à part. |
| À compléter (`MISSING`) | Conditions incomplètes. Dénombrée à part, jamais un zéro. |
| Essai | Fiche sans début payant, en essai (`TRIAL`) : aucune mensualité (`NONE`). Comptée dans « Fins d'essai » si son dernier jour tombe dans les 30 jours. |
| Résiliations prévues | Fiches dont la date d'effet de résiliation confirmée est future et qui ne sont pas encore résiliées. Jusqu'à cette date, la mensualité reste comptée. |
| Suspension | La fiche passe en situation « Suspendue » ; sa mensualité est « En pause » si la facturation l'est. Son restant dû reste compté. |
| Renouvellements, fins d'essai | Prochain renouvellement et dernier jour d'essai dans les 30 prochains jours. |
| À traiter | Écoles qui ont au moins une prochaine action. |
| Moniteurs, élèves | Membres actifs de l'école rattachée, par rôle. Un nombre, jamais une personne ; rien sans école rattachée. |

Toute autre impossibilité de calcul remonte en erreur : la lecture échoue (503) et l'écran le dit, sans montant. Une fiche sans école ni début payant ne fait pas échouer le tableau : le calcul de la mensualité n'est appelé que pour une fiche payante (garde dans un `CASE`, car un `LEFT JOIN LATERAL … ON` évaluait quand même la sous-requête).

## Prochaines actions

Par ordre de priorité : suspension à venir (seulement si la suspension automatique est active), retard, envoi de facture en échec ou incertain (hors facture annulée par un avoir), relance ou avertissement non remis (alerte ouverte par T09), demande ouverte, conditions à compléter, ouverture inachevée. Douze actions au plus par école.

## Détail d'un indicateur

Chaque chiffre du relevé est un bouton. Il filtre la liste sur les écoles qui contribuent à ce total et affiche leur somme (« Restant dû · 2 écoles · 360.00 CHF »). Chaque ligne mène à la fiche, dont la facturation montre les documents et règlements. Le test d'intégration vérifie, école par école, que les chiffres du tableau égalent ceux de `GET /v1/platform/clients/:id/billing`.

Une saisie de règlement passe par la facturation de la fiche : seule la réponse durable du serveur déclenche une relecture du tableau. Une réponse perdue n'affiche aucune confirmation et ne relit rien. Pendant la relecture, les chiffres restent affichés et l'écran indique « Actualisation… ».

## Limites

- Période de 367 jours au plus. La liste s'arrête à 500 écoles et le signale ; les totaux portent sur toutes.
- Recherche et filtres s'appliquent côté navigateur à la liste relue.
- Aucun compteur d'usage : aucun agrégat défini n'existe. Aucun accès aux élèves, trajets ou messages n'a été ajouté ; la passerelle refuse tout champ hors liste.

## État

Exécuté le 1er décembre 2026 sur PostgreSQL 17 : 10 tests d'intégration du tableau, les 18 fichiers plateforme (316 tests), 10 tests web, typage et build API et web. Écran vu dans l'aperçu (Edge, 1440, 820 et 390 px, clair et sombre). Reste à essayer par le porteur : données réelles d'une école, lecteur d'écran.

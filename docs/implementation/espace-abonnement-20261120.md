# R01-T08 — Espace abonnement, factures et demandes de l'école (#460)

Écrit le 22 novembre sur `tomyrms/r01-t08-espace-ecole`, sans exécution (règle du porteur du 13 novembre), puis fusionné dans `master` avec #455 à #459.
Qualifié le 1er décembre 2026 sur PostgreSQL 17, dans le navigateur de l'e2e et sur la CI : voir [Qualification du 1er décembre 2026](#qualification-du-1er-décembre-2026). Rien n'est déployé.

## Périmètre

- Rubrique web « Abonnement » du portail de gestion, responsive, ouverte depuis le compte de l'école sur iPhone et iPad. Aucune copie du back-office en Swift.
- Offre, modules, essai, conditions initiales et mensuelles, changements à venir, prochaine période et prochaine échéance.
- Factures et avoirs émis, solde, règlements confirmés, téléchargement du document déjà conservé.
- Demandes de changement d'offre ou de modules, de résiliation et de régularisation, avec suivi séparé de la demande, de la décision et de la fin effective.
- Côté équipe Drivy : réponse, confirmation, changement de date ou reprise, boîte des demandes.

## Autorisation

- Le responsable est un membre actif de rôle `ADMIN`. `drivy.current_school_commercial` ne dépend pas de l'état de l'école : une école archivée, suspendue ou résiliée garde ses documents, son contact et sa demande de régularisation, sans se réactiver.
- Élèves, moniteurs et personnes extérieures sont refusés au serveur. Une facture d'une autre école répond 404, y compris pour une personne responsable ailleurs.
- Une demande ne modifie ni l'offre ni les modules. Seule une décision de l'opérateur le fait.

## Modèle

Migration `20261120_school_commercial_space.sql`. Aucune donnée n'est créée.

- `platform_commercial_request` : source, auteur, modules demandés, type `REGULARIZATION`, statut `REVOKED`, une seule demande ouverte par type et par fiche.
- `platform_termination_decision` : journal append-only des changements de date et des reprises, RLS forcée.
- `platform_commercial_notice` : un avis par événement, version et destinataire, donc aucun doublon au rafraîchissement ou à la reprise.
- `push_notification` : catégorie `COMMERCIAL`, texte générique sans montant, envoyée aux responsables à chaque réponse de Drivy.

## Routes

Sous `/v1/schools/:schoolId/subscription` :

- `GET /` : vue de l'école, avec ETag.
- `POST /requests` : demande, idempotente.
- `POST /requests/:requestId/withdraw` : retrait tant que la demande est ouverte, avec `If-Match`.
- `POST /notices/read` : avis marqués lus.
- `GET /invoices/:invoiceId/document` : PDF conservé. Cette route n'en génère jamais.

Côté plateforme :

- `POST /v1/platform/clients/:id/commercial/requests/:requestId/revision` : nouvelle date ou reprise.
- `GET /v1/platform/commercial-notices` et `POST /v1/platform/commercial-notices/read`.

Contrats `school-subscription.json` et `platform-commercial.json` générés. L'OpenAPI canonique 3.11.0 n'est pas modifié. Les routes appelées par le web sont déclarées dans la passerelle.

## Règles de résiliation

- Une résiliation envoyée reste « En attente de confirmation », sans date d'effet.
- L'école voit les changements programmés jusqu'à la date de fin confirmée. Les changements prévus à cette date ou après ne sont plus annoncés.
- Une fois confirmée, elle ne se retire plus. Changer la date ou reprendre le service est une nouvelle décision de l'opérateur, visible par l'école, possible seulement avant la date d'effet.
- Une reprise après la date d'effet est refusée, car elle relancerait le rattrapage des périodes et créerait des factures.
- Accepter une régularisation ne réactive rien.

## Limites

- Une école résiliée de façon effective ne peut pas être reprise par cette voie. Le parcours de réactivation reste à décider.
- La lecture des avis est partagée entre les responsables d'une même école.
- Aucun courriel n'est envoyé : le homelab n'a pas de SMTP.
- Avancer une résiliation à aujourd'hui peut laisser une facture de la période du jour, à corriger par un avoir.
- L'index d'unicité fait échouer la migration si des demandes ouvertes en double existent déjà. À contrôler avant le déploiement.
- Sur une décision déjà close, la route opérateur peut répondre 404 si le verrou masque la ligne. Comportement antérieur, l'`If-Match` répond normalement 412 avant.
- L'aperçu de la rubrique est en lecture seule, avec des données synthétiques.

## Qualification du 1er décembre 2026

Exécuté avec Node 24 et PostgreSQL 17 (conteneur local jetable). Données synthétiques, aucun montant ni identité réels. Aucune facturation réelle, aucun courriel, aucun déploiement.

| Critère de #460 | Preuve |
| --- | --- |
| Offre, fin d'essai, factures et échéances sur mobile et ordinateur | E2e navigateur `scripts/dev/check-platform-commercial.ts` : fin d'essai comparée à la date du contrat, facture émise retrouvée avec son numéro, son montant et l'échéance, date et mensualité des conditions programmées. Captures bureau (20, 22) et mobile 390 px sans défilement horizontal (21). Rendus dans `apps/web/test/subscription-page.test.tsx`. |
| Montants et soldes = facture et écritures confirmées | API « un brouillon reste invisible ; montants et soldes… ». E2e : montant de la ligne, solde dû et échéance égaux à la facture émise, montant initial, mensualité contractuelle et tarif des premières périodes. Les rendus couvrent aussi le tarif après la remise temporaire et les conditions futures. |
| Un changement d'offre ne touche pas les modules avant décision | API « une demande de changement ne touche ni l'offre ni les modules… » et « une demande de modules seuls reste une demande » ; e2e : demande de l'école reçue une fois, aucune attribution d'offre ni ajustement de modules, puis refus lu par l'école, droits inchangés. |
| Résiliation « en attente » jusqu'à confirmation, date d'effet visible | API « reste en attente jusqu'à la confirmation… » ; e2e : « En attente de confirmation » côté école, puis « Confirmée » et la date d'effet acceptée après la décision ; rendus des deux états. |
| Pas de demandes contradictoires (concurrence, reprise) | API « deux envois simultanés ne créent qu'une seule demande », rejeu et conflit de clé, et « réponse perdue » : le reçu `operations/:id` désigne la demande créée, le rejeu ne crée rien ; e2e : réponse coupée par le navigateur, « Vérifier le résultat » confirme une seule demande en base. |
| École suspendue : documents et contact, sans réactivation | API « droits conservés » : suspension active, factures lues et PDF téléchargé, contact, régularisation, retrait et lecture des avis, suspension toujours active ; essai terminé et école archivée de même. Rendus : suspendu, essai terminé, résilié. |
| Aucune facture d'un autre établissement | API « deux écoles facturées : chacune ne lit et ne télécharge que ses propres factures », « un rôle cumulé ouvre seulement l'école où il est responsable », reçu d'une autre personne en 404. |
| Vide, téléchargement en échec, réponse perdue, demande refusée | Rendus : état vide, document indisponible, messages d'échec (réseau, 503, 401, 403, 404, document non prêt) ; e2e : échec 503 du relais puis téléchargement du PDF par le même bouton, réponse perdue reprise, demande refusée avec la réponse de Drivy. |
| Accès iOS/iPadOS sans copie Swift, réservé à l'administration | `SchoolEntryDestinationTests.subscriptionOpensTheWebSectionForTheAdministrationOnly` : lien vers la rubrique web, sans paramètre, administration seule ; le serveur refuse élève, moniteur et personne extérieure (API « accès »). |
| Notifications sans doublon | API « avis » : une entrée par événement, aucun doublon à la relecture, une seule notification push générique au responsable. |

Le refus d'accès (403) au téléchargement indique « Ce document n’est pas disponible avec vos accès. ».

Suites lancées avec Node 24 et PostgreSQL 17. `school-subscription` (22 cas), `platform-commercial`, `platform-billing`, `platform-dunning` et les tests de modèle, de QR et de contrat de la plateforme (210 cas au total). Typage et build de l'API et du web, suite complète du web. CI navigateur et Swift dans la PR #512.

## Limites restantes

- Notification push : enregistrement et contenu vérifiés en base, aucune réception sur un appareil réel.
- Lecteur d'écran : rôles et libellés vérifiés dans les rendus et l'e2e, pas de passe VoiceOver ni NVDA.
- Ouverture depuis l'app : URL et réservation à l'administration testées, aucun essai sur un iPhone ou un iPad physique.

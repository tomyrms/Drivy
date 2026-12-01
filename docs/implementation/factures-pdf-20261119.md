# R01-T07 — Factures PDF avec QR-facture suisse et envoi (#459)

Qualification du 1er décembre 2026 sur le socle d’émission de #457 et de règlements de #458. Aucune mise en service de la facturation.

## Périmètre

- PDF d'une facture émise, généré depuis son instantané, conservé et identifié par révision et empreinte SHA-256.
- Section de paiement QR suisse pour une facture à payer. Un avoir, une facture créditée ou à zéro et un document créé après un règlement partiel sont rendus sans ordre de paiement. L’original déjà conservé reste accessible par sa révision. Le solde courant figure dans les vues de facturation.
- Téléchargement authentifié par l'équipe de plateforme ou, via l’espace Abonnement (#460), par l’administration de l’école pour ses propres documents.
- Aperçu puis envoi au contact de facturation de l'école, par une file durable et chiffrée, avec renvoi explicite.
- Hors périmètre : rappel avec QR au solde (#461), espace de l'école (#460), envoi planifié du PDF.

## Référentiel QR

Les [directives SIX QR-facture v2.4](https://www.six-group.com/dam/download/banking-services/standardization/qr-bill/ig-qr-bill-v2.4-en.pdf) sont valables depuis le 14 novembre 2026. Le [guide de présentation SIX](https://www.six-group.com/dam/download/banking-services/standardization/qr-bill/style-guide-qr-bill-en.pdf) fournit la grille d’impression A4.

- Compte CH ou LI de 21 caractères, adresses structurées, créancier égal au titulaire.
- QR-IBAN (IID 30000 à 31999) avec référence QRR, IBAN ordinaire avec référence SCOR. Aucun QR-IBAN n'est supposé.
- Montant et référence du QR identiques à la facture. Ils sont relus en base, sous le verrou de la fiche, au moment de conserver le document.
- Le jeu latin étendu est validé en NFC dans l’API et en base. Le PDF et la section de paiement embarquent Liberation Sans 2.1.5 (SIL OFL 1.1) pour afficher les mêmes lettres que le QR. [Distribution officielle](https://github.com/liberationfonts/liberation-fonts/releases/tag/2.1.5).
- Une donnée absente ou incohérente refuse le document à payer et indique ce qu'il faut corriger.

## Modèle

La migration `20261119_platform_invoice_documents.sql` introduit les documents et les envois. La migration `20261201_platform_invoice_delivery_confirmation.sql` complète les contrôles d’envoi sans réécrire les documents ni les demandes déjà conservés.

- `platform_invoice_document` : le PDF conservé, sa révision, son mode de paiement, sa référence, son montant et son empreinte. Une garde refuse toute réécriture et toute suppression.
- `platform_invoice_delivery` : une demande d'envoi, son contenu chiffré, son adresse masquée, ses tentatives et son issue.
- RLS forcée sur les deux tables. L'application ne reçoit aucun droit de lecture sur le contenu chiffré.
- Le rôle `drivy_billing_mailer` n'a aucun droit de table. Il prend un envoi, relit son autorisation sous le bail et consigne son issue par des fonctions dédiées.

## Routes

Sous `/v1/platform/clients/:id` :

- `POST /invoices/:invoiceId/document` : génère ou rend le document.
- `GET /invoices/:invoiceId/document?revision=` : télécharge le PDF.
- `GET /invoices/:invoiceId/delivery/preview` : destinataire, objet, texte, pièce jointe, historique d’incertitude, problèmes bloquants et `previewToken` signé. La réponse est servie sans cache.
- `POST /invoices/:invoiceId/delivery` : met l’envoi en file avec `operationId`, `confirm`, `resend` et `previewToken`. Quand l’adresse, le mode de paiement ou l’envoi présenté ont changé, un nouvel aperçu est requis.

Les commandes sont versionnées et idempotentes. Le contrat `platform-billing.json` est régénéré, l'OpenAPI canonique 3.11.0 n'est pas modifié.

## États d'envoi

- `QUEUED`, `PROCESSING` : en attente ou en cours.
- `ACCEPTED` : le serveur SMTP a accepté le message. La réception et la lecture restent inconnues.
- `FAILED` : refus définitif ou tentatives épuisées (cinq au plus).
- `UNCERTAIN` : issue inconnue après une coupure, un bail expiré ou un changement de contact pendant une tentative. Le renvoi demande une nouvelle confirmation explicite même après l’échec certain d’un envoi plus récent.
- `CANCELLED` : le QR ne correspond plus au solde, la facture a été créditée, ou le contact de facturation a changé pendant l’attente. La charge chiffrée est retirée de la file.

Seul `ACCEPTED` marque la facture envoyée. Aucune issue ne modifie un paiement ou une échéance, et ni la génération, ni l'envoi, ni un scan ne confirment un règlement.

## Web

- Onglet Factures : création du document, téléchargement, aperçu, envoi et renvoi.
- Relais BFF en liste fermée pour les quatre routes.

## Limites

- Le service relit le règlement et le bail juste avant de transmettre le message au transport. Dès cette transmission, un changement de contact ou de solde ne peut plus rappeler le PDF. Le rapprochement manuel traite un éventuel trop-perçu.
- L’envoi commercial reste désactivé par défaut. La [mise en service R01](mise-en-service-r01-20261123.md) décrit la création du rôle de connexion, les paramètres privés et l’activation explicite par `BILLING_MAIL_ENABLED=true`.
- L’émetteur, le compte bancaire et le régime fiscal réels restent à renseigner par le porteur. Les tests utilisent exclusivement des données de recette et un transport injecté. Aucun envoi de facture ni déploiement n’a eu lieu.

## Qualification du 1er décembre 2026

| Critère | Preuve |
| --- | --- |
| PDF lisible, QR décodable | Rendus contrôlés sur ordinateur, à 390 px et à 300 ppp. `platform-invoice-qr.test.ts` rouvre le PDF A4 et décode le QR à 150 et 300 ppp, mesure ses 46 mm et compare toutes les valeurs aux cas IBAN/SCOR et QR-IBAN/QRR dérivés des exemples SIX. |
| Données invalides refusées | Tests du compte, de la référence et des champs requis. Sur PostgreSQL, une adresse non conforme ou un compte manquant empêchent l’émission et la consommation d’un numéro. Un test émet avec une adresse en latin étendu et un autre compare les lettres du PDF à celles décodées. |
| Document stable et correction par avoir | Même révision, mêmes octets et même SHA-256 après régénération et après changement de l’émetteur. Avoir séparé sans QR. Original conservé et solde exact après règlement partiel. |
| Reprise et incertitude | Rejeu, accès concurrent, bail expiré, temporisation et cinq tentatives au plus. Une adresse modifiée impose un nouvel aperçu et révoque les demandes en attente. Un échec ultérieur laisse visible toute incertitude antérieure. |
| Échec SMTP | Le transport injecté refuse l’envoi. Le test compare l’échéance, le solde et les écritures de paiement avant et après. |
| Isolation | Tests de téléchargement par un compte anonyme, un compte d’école et pour un identifiant appartenant à une autre école. Le relais web exige une session, applique son contrôle CSRF à la confirmation et relaie le jeton signé. |
| Aucun règlement implicite | Génération, lecture du QR et acceptation simulée laissent le journal des règlements vide. Les règlements continuent à passer par le parcours de #458. |

La recette d’impression sur papier et la lecture avec une application bancaire restent à faire au moment de la mise en service. Les vérifications du lot utilisent les rendus numériques et un décodeur QR indépendant.

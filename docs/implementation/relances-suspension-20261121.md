# R01-T09 — Relances, suspension et réactivation (#461)

Le socle est arrivé dans master avec l'épic R01. Le 1er décembre 2026, la branche `tomyrms/drivy-461-impayes-suspension` y ajoute l'envoi des rappels par courriel et la qualification sur PostgreSQL. Rien n'est déployé : aucune relance, aucun courriel ni aucune suspension réelle n'est activé.

## Règle retenue

- Suspension après deux mois calendaires depuis l'échéance de la plus ancienne somme encore due. Le délai se règle globalement (1 à 12 mois) et par exception d'école (1 à 24 mois).
- Fin de mois bornée : 31 décembre + 2 mois donne le 28 ou 29 février. Le calcul porte sur des dates, le jour courant est celui de Zurich.
- Un paiement partiel laisse la facture en tête : l'ancienneté ne repart pas de zéro. Un rappel ne la modifie pas non plus.
- La politique est créée **désactivée** : ni rappel, ni avertissement, ni suspension tant qu'un opérateur ne l'a pas activée. La suspension automatique exige les rappels actifs.

## Modèle

Migration `20261121_platform_dunning_suspension.sql`. Aucune donnée n'est créée, `school.status` n'est jamais modifié.

- `platform_dunning_policy` : paliers de rappel (3, 15 et 30 jours par défaut), délai, avertissement (14 jours), alerte de fin d'essai (7 jours), versionnés.
- `platform_dunning_exception` : `DELAY` ou `HOLD`, temporaire, motivée, une seule active par fiche, révocable.
- `platform_dunning_step` : une étape par facture, cycle et palier. Cette unicité rend un passage relancé sans double effet.
- `platform_commercial_suspension` : causes `PAYMENT` et `MANUAL` distinctes, seul le passage `ACTIVE` vers `LIFTED` est permis.
- `platform_commercial_alert` : fin d'essai, nouveau retard, remise en échec, suspension à venir ou effective.
- RLS forcée sur ces tables, aucun droit direct pour l'application.

## Décisions

- Une date de suspension annoncée n'est jamais avancée.
- Seul un avertissement lu, envoyé ou confirmé par un opérateur autorise la suspension automatique. Une remise en échec ouvre une alerte et attend une confirmation motivée.
- Le règlement qui solde la dette lève la suspension `PAYMENT` dans la même transaction. Il ne lève ni une suspension `MANUAL`, ni une résiliation, ni un archivage.
- Facturation pendant la suspension : selon le paramètre du contrat. En `PAUSE`, aucune période n'est préparée et les factures émises restent intactes.

## Courriel des rappels (1er décembre 2026)

Migration `20261202_platform_dunning_mail.sql`. Les rappels et l'avertissement passent par le service d'envoi des factures (`billing:mail`, #459). Il n'y a ni second transport, ni second service.

- **Double interrupteur, fermé par défaut.** La politique porte `mailEnabled` : il est faux à la création et exige les rappels, à l'API comme en base. Le service lui-même ne tourne qu'avec `BILLING_MAIL_ENABLED=true`. Sans SMTP, rien ne part.
- **Destinataire commercial.** C'est le contact de facturation de la fiche (`contact_email`). La console ne montre que l'adresse masquée, et le journal ne garde ni l'adresse ni le texte.
- **Un courriel au plus par étape.** L'unicité sur l'étape fait qu'un passage rejoué ne met rien de plus en file.
- **Rien n'est stocké.** Le texte est rendu à la prise en charge, à partir des faits du moment : facture, école, échéance, solde et, pour l'avertissement, la date de suspension. Il n'y a ni pièce jointe ni donnée de paiement, car la facture et sa section QR ont déjà été remises.
- **Autorisation relue juste avant l'envoi.** Rien ne part pour une dette soldée (`SETTLEMENT_CHANGED`), une exception d'arrêt (`ON_HOLD`), une école déjà suspendue (`SUSPENDED`), une étape plus récente (`SUPERSEDED` : seul l'avertissement part quand il tombe avec un rappel) ou une adresse changée (`CONTACT_CHANGED`).
- **Échecs visibles.** Les cas suivants ouvrent l'alerte « Relance non remise » de l'étape :
  - un refus (`SMTP_REJECTED`) ;
  - une issue incertaine (`SMTP_UNCERTAIN`, jamais rejouée) ;
  - un bail perdu (`LEASE_EXPIRED`) ;
  - une fiche sans adresse (`NO_RECIPIENT`) ;
  - un courriel resté deux jours en file sans service (`NOT_SENT`).
  Un serveur injoignable est repris plus tard, cinq tentatives au plus, et seulement dans ce délai.
- **Effet sur la suspension.** Un avertissement dont le courriel a échoué compte comme non remis, même si la notification de l'application est partie. La suspension automatique attend alors la lecture par l'école ou la confirmation motivée d'un opérateur.
- **Console.** L'interrupteur « Envoyer aussi par courriel » est dans la politique. Pour chaque étape, l'historique montre l'état du courriel, sa cause d'échec et l'adresse masquée.

## Opérations pendant une suspension

- Fermées au serveur, quel que soit l'âge du client : création, leçon improvisée, déplacement, invitation et renvoi, formation, attribution, examen. Les modules sont fermés par leur propre droit.
- Permises : lecture, rejeu d'un reçu, démarrage et fin d'une leçon déjà planifiée, capture et envoi du trajet, observations, bilan, annulation, demande de changement d'un élève, synchronisation.
- Le refus est un 403 `MODULE_NOT_ENTITLED`. L'iPhone et l'iPad affichent le motif renvoyé par le serveur au lieu de « Tes accès ont changé ».

## Routes et interfaces

- `/v1/platform/dunning/policy`, `/v1/platform/dunning/run`, `/v1/platform/commercial-alerts` et les commandes du dossier de relance d'une fiche.
- Contrat `platform-dunning.json` généré, OpenAPI canonique 3.11.0 non modifié. Routes déclarées dans la passerelle web.
- Console : rubrique des relances et dossier de la fiche. Espace école : facture, échéance et reste dû, sans motif, auteur ni exception.
- Le service `billing-worker` enchaîne la facturation puis les relances, avec des compteurs seulement dans les journaux.

## Limites

- Les rappels sont des avis dans l'espace école et des notifications push. Le courriel est prêt mais désactivé : il n'y a pas de SMTP sur le homelab, et le porteur refuse ce coût avant la mise en production. Le rappel ne joint pas de nouveau QR au solde : il renvoie à la facture déjà transmise.
- Une acceptation par le serveur SMTP n'est ni une preuve de livraison ni une preuve de lecture. Elle compte comme un envoi, comme pour les factures.
- Sans responsable joignable, l'avertissement reste sans remise : la suspension automatique attend alors la confirmation d'un opérateur.

## Tests exécutés (1er décembre 2026, PostgreSQL 17)

- `apps/api/test/platform-dunning.integration.test.ts` : 28 cas sur 28. Ils couvrent :
  - la politique, les droits, la fin de mois, février et le fuseau ;
  - le paiement partiel, l'idempotence et le passage concurrent ;
  - l'avertissement, la remise en échec, les causes distinctes, les exceptions, l'archivage et la pause ;
  - les opérations permises et fermées, les alertes et la vue école ;
  - la course entre règlement et passage, dans les deux ordres ;
  - six cas de courriel : désactivé par défaut, envoi unique, refus qui retient la suspension, incertitude, reprise et bail perdu, dette soldée, adresse changée, file expirée, fiche sans adresse ;
  - les garde-fous.
- `apps/api/test/billing-mail.test.ts` : texte du rappel et de l'avertissement.
- `apps/web/test/platform-model.test.tsx` : politique, état du courriel et contrat du dossier.
- Compléments dans `subscription-model.test.ts` et `SchoolEntitlementsTests.swift`.

## Reste à qualifier

- Envoi réel par un serveur SMTP : à faire avant la mise en production, avec l'accord du porteur.
- Console et espace école dans un navigateur, sur mobile et ordinateur, avec clavier et lecteur d'écran.
- Code Swift : non compilé. Refus affiché sur iPhone et iPad à vérifier.
- Notification push réelle.

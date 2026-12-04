# Mise en service et recette de l'épic R01 (#463)

Recette [#463](https://github.com/tomyrms/Drivy/issues/463) de l’[epic #452](https://github.com/tomyrms/Drivy/issues/452). Les dix lots précédents sont réunis sur [`45e28c67`](https://github.com/tomyrms/Drivy/commit/45e28c67d868339b921afa51e242def5f551dfa7). Le 4 décembre 2026 UTC, les huit parcours ont été confirmés sur le code de [`372f4ea5`](https://github.com/tomyrms/Drivy/commit/372f4ea569348e311d351a9f52c1afef250aa4ab), rebasé sur [`e4f618f2`](https://github.com/tomyrms/Drivy/commit/e4f618f21998439ccb83eb657c0e7b29d0c9e3c3) qui inclut les audits web #521 et #522. Les essais utilisent des écoles et des opérateurs synthétiques, PostgreSQL 17 isolé, Keycloak et Mailpit de recette. La procédure d’activation commerciale s’applique à une future mise en service avec accord du porteur. [Rejeu Chromium étendu](https://github.com/tomyrms/Drivy/actions/runs/47299408214), [CI API et web](https://github.com/tomyrms/Drivy/actions/runs/47299395140), [relevé de fusion et de déploiement](https://github.com/tomyrms/Drivy/pull/519).

## Paramètres à fournir

Aucune de ces valeurs ne va dans le dépôt, la CI ou les journaux.

| Paramètre | Où | Décision du porteur |
| --- | --- | --- |
| Opérateurs initiaux | Console, invitation | Qui, en sachant que tout opérateur actif a les mêmes droits |
| Émetteur et compte bancaire | Console, facturation | Raison sociale, adresse, IBAN ou QR-IBAN réels |
| Fiscalité | Console, facturation | Mode TVA, numéro, taux, prix TTC ou HT, à faire valider |
| Prix et remises | Offre et conditions de chaque école | Montant initial, mensualité, remise, délai de paiement |
| Essai | Conditions de chaque école | Durée |
| Relances | Politique | Paliers (défaut 3, 15, 30 jours), délai de suspension (défaut 2 mois), avertissement (défaut 14 jours) |
| Pendant une suspension | Conditions | Facturation poursuivie ou en pause |
| Service de facturation | Hôte | Rôle de connexion membre de `drivy_billing_worker`, `BILLING_WORKER_DATABASE_URL` |
| Envoi des factures et relances | Hôte | Serveur SMTP et expéditeur à fournir. Rôle membre de `drivy_billing_mailer`, `BILLING_MAIL_DATABASE_URL`, `BILLING_OUTBOX_KEY` (64 caractères hexadécimaux), `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, identifiants SMTP, `BILLING_MAIL_FROM`. `BILLING_MAIL_ENABLED=true` dans l'API et le service uniquement à l'étape 9. |

L'envoi commercial est désactivé par défaut, y compris si le transport d'invitation existe. Dans ce cas, les factures restent téléchargeables et l'envoi est refusé (`BILLING_MAIL_NOT_CONFIGURED`). Le homelab n'a pas de SMTP. Les rôles de groupe `drivy_billing_worker` et `drivy_billing_mailer`, que créent les migrations `20261117` et `20261119`, sont préparés avant les migrations par `infra/deploy/prepare-technical-roles.sql` (#499, étape 1 ci-dessous). Les rôles de connexion de ces deux services, membres de ces groupes, restent à créer à leur mise en service (étapes 6 et 9) : aucun script ne les prépare encore, contrairement à `prepare-invitation-mailer.sql`.

## Mise en service progressive

Chaque étape attend l'accord du porteur et se contrôle avant la suivante.

1. Sauvegarder la base, relever le SHA déployé et la liste des migrations appliquées. Puis, en superutilisateur sur CT113, préparer les rôles techniques avant toute migration : `runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 -d drivy_refonte < /root/drivy-deploy/prepare-technical-roles.sql` ([procédure](deploiement-refonte.md#3-installer-une-release-et-ses-migrations)). Sur le homelab, les deux rôles de facturation existent depuis le 30 novembre 2026 : la commande vérifie leurs attributs et ne recrée rien.
2. Rejouer les migrations sur une copie de la base. Contrôler : aucune facture, aucune fiche créée pour une école existante, `school.status` inchangé, politique de relance désactivée.
3. Déployer API et web, **sans** `billing:worker` ni `billing:mail`.
4. Inviter les opérateurs, renseigner l'émetteur, rattacher explicitement les écoles existantes.
5. Sur une école d'essai : conditions, début payant, brouillon, émission manuelle, PDF, règlement.
6. Lancer `billing:worker`. Politique toujours désactivée, il ne traite que les fiches dont la facturation planifiée est activée. Activer une seule fiche et contrôler un passage.
7. Activer les rappels, sans suspension automatique. Observer au moins un cycle.
8. Activer la suspension automatique en dernier, après relecture des écoles annoncées dans le tableau de bord.
9. Après la recette de l'envoi, de la reprise et de l'état incertain sur un SMTP de test, activer `BILLING_MAIL_ENABLED=true` dans l'API et le service `billing:mail`, puis démarrer le service avec son rôle dédié.

## Surveillance et arrêt

- Les journaux du service ne donnent que des compteurs. Un `en échec` non nul ou « passage temporairement indisponible » répété demande un contrôle.
- Le tableau de bord et les alertes commerciales montrent retards, envois en échec et suspensions à venir.
- Arrêter les nouveaux effets, du plus ciblé au plus large : exception `HOLD` sur une école, arrêt de sa facturation planifiée, désactivation de la suspension automatique, désactivation des rappels, arrêt de `billing:worker` et `billing:mail`.
- Reprise : relancer le service. L'unicité par facture, cycle et palier empêche un double rappel, et un verrou empêche deux passages simultanés.

## Sauvegarde et retour arrière

- Les migrations sont additives et sans script inverse. Un retour de code laisse les tables en place.
- Une restauration efface tout ce qui a été écrit depuis la sauvegarde, y compris factures et règlements. Elle ne se fait pas sans décision du porteur.
- Un retour arrière n'annule ni une facture émise, ni un courriel ou une notification envoyés, ni un QR transmis. Une facture émise se corrige par avoir.

## Recette de bout en bout

| Parcours | Statut | Preuve |
| --- | --- | --- |
| 1. Inviter, accepter, exercer les droits et révoquer | PASS | Chromium, Keycloak, BFF et PostgreSQL. Le second opérateur voit les droits après confirmation, invite à son tour puis reçoit 403 après révocation. L’invitation qu’il a émise est fermée. Suites `check-platform-team.ts` et `platform-operators.integration.test.ts`. |
| 2. Générer et copier un code, ouvrir l’école, retrouver la préparation et rejouer après fermeture ou réponse perdue | PASS | Chromium vérifie la génération et la copie dans le presse-papiers. Le BFF et PostgreSQL vérifient le reçu, la concurrence et l’unicité de l’école et de la fiche. Sur Apple, `SchoolRootEntryTests` vérifie saisie, compte nouveau ou existant, réponse perdue, relance de l’app et accès à la préparation avec réseau synthétique. 7 tests réussis sur iPhone 17 Pro et 7 sur iPad Air 11 pouces (M4), iOS/iPadOS 26.4.1, sur les mêmes sources iOS et scripts de test que le candidat. [iOS de #513](https://github.com/tomyrms/Drivy/actions/runs/46758789834), [rejeu dédié sur `ae2baa2f`](https://github.com/tomyrms/Drivy/actions/runs/46769715476). |
| 3. Attribuer offre et modules, saisir les conditions, démarrer, terminer et prolonger l’essai, confirmer le payant | PASS | Depuis les formulaires de la console, contrôle de deux versions, de la remise, des transitions dans Abonnement et de l’absence de dette à la fin de l’essai. Le payant est confirmé une fois, sans activation planifiée. Suites `check-platform-offers.ts` et `check-platform-commercial.ts`. |
| 4. Émettre l’initial et la mensualité, vérifier PDF, QR, téléchargement et envoi | PASS | Deux numéros distincts, CHF 400.00 et CHF 90.00 après remises. Le PDF de la facture initiale téléchargé par l’école est identique à la pièce jointe reçue par Mailpit. Le rejeu ne produit pas un second courriel. Les deux QR ont été décodés à 300 ppp et comparés aux champs prescrits par SIX. |
| 5. Régler partiellement puis solder, corriger et rapprocher | PASS | Solde école et tableau opérateur coïncident après chaque commande sur les deux factures. En centimes, facturé 49 000 et mensualité 9 000. Encaissé / restant dû 10 000 / 39 000, puis 49 000 / 0, puis 48 000 / 1 000 après correction. Le règlement initial est conservé et lié au remplacement. |
| 6. Retard, relance, exception, suspension et levée, avec règlement concurrent | PASS | PostgreSQL à jours contrôlés. Un rappel par palier, remise SMTP à Mailpit, exception motivée, avertissement préalable et levée sur règlement. Les tests verrouillent successivement le règlement et le job pour vérifier les deux ordres. L’avertissement en échec attend une confirmation. Suite `platform-dunning.integration.test.ts`. |
| 7. Désactiver et réactiver un module avec un engagement et un ancien client | PASS | Offre modifiée depuis la console. Sur PostgreSQL, des appels directs aux routes existantes reproduisent un client qui continue d’appeler sans relire ses droits. Les nouveaux usages sont bloqués, l’engagement et l’historique restent accessibles selon la matrice, puis la même conversation retrouve l’envoi. Suites `check-platform-offers.ts` et `platform-offers.integration.test.ts`. |
| 8. Demander et confirmer la résiliation, arrêter les périodes et conserver les documents | PASS | Le responsable soumet la date depuis Abonnement. L’opérateur confirme séparément. La date s’affiche, l’échéancier s’arrête, le même PDF se télécharge encore. Les scénarios API couvrent la date effective et le refus des périodes après celle-ci. Suites `check-platform-commercial.ts`, `school-subscription.integration.test.ts` et `platform-billing.integration.test.ts`. |

## Contrôles transversaux

| Critère | Statut | Preuve |
| --- | --- | --- |
| Autorisations et isolation | PASS | Deux écoles facturées. Les deux responsables ne lisent et ne téléchargent que leurs documents. Un opérateur ne reçoit aucun droit pédagogique. Les tests relisent les droits sur PostgreSQL avec RLS forcée et vérifient révocation, rôles scolaires et accès sans session. |
| Écritures durables, concurrence, échéancier et jobs | PASS | Suites d’ouverture, règlements, facturation et relances sur PostgreSQL. Rejeu avec la même clé et réponse perdue, conflit de version, échéances 29/30/31 et bissextile, reprise des jobs. Les tests couvrent aussi la remise en échec et le bail d’envoi expiré. |
| Web bureau et mobile | PASS | Chromium 153.0.8010.12, bureau et viewport 390 × 844. Les 261 contrôles de `check-school-opening.ts --extended=code` couvrent l’espace école, le tableau de bord, le débordement horizontal, la restitution de focus avec Échap et la copie du code. Captures synthétiques et résultats du [rejeu sur `372f4ea5`](https://github.com/tomyrms/Drivy/actions/runs/47299408214). |
| PDF et QR suisse | PASS | Contrôle visuel des deux factures A4 à 300 ppp et en vue mobile réduite à 390 px. Décodeur indépendant jsQR, QR de 46 × 46 mm, devise, montants, références SCOR et modulo 97. Tests de rendu avec les cas IBAN/SCOR et QR-IBAN/QRR de l’annexe A. [Directives SIX v2.4](https://www.six-group.com/dam/download/banking-services/standardization/qr-bill/ig-qr-bill-v2.4-en.pdf), [guide de présentation](https://www.six-group.com/dam/download/banking-services/standardization/qr-bill/style-guide-qr-bill-en.pdf). |
| Migrations sur une copie du homelab | PASS | Restauration locale d’une sauvegarde vérifiée de `14c7999b`, rôles techniques du déploiement et propriétaire sans privilège d’administration. Passage de 84 à 86 migrations, avec empreintes relues. Une école active et une fiche avant et après, zéro facture, zéro suspension, zéro courriel en file, toutes les options de relance désactivées. |
| Aperçu et recette courte | PASS sur l’aperçu avant fusion | [Homelab](https://drivy.shulker.ch/app/) vérifié avec la balise `drivy-build` de `14c7999b`. Le déploiement suit la fusion et une sauvegarde vérifiée. Le SHA fusionné, le SHA servi et les vérifications sont consignés dans la section Déploiement homelab de la [PR #519](https://github.com/tomyrms/Drivy/pull/519). |
| Paramètres et limites | PASS | Tableau des paramètres privés, procédure progressive, surveillance, reprise, sauvegarde et retour arrière dans cette fiche. |

La recette PDF couvre un rendu numérique. Impression physique, lecture par une application bancaire, paiement bancaire, appareil physique et VoiceOver restent `NOT_EXECUTED`.

La campagne initiale a exécuté localement 392 tests API ciblés (23 fichiers) sur PostgreSQL 17 et 1 182 tests web, plus un échec attendu. Les scripts des données fictives ont été rejoués avec `psql` dans un conteneur Linux. Le [rejeu CI API et web](https://github.com/tomyrms/Drivy/actions/runs/47299395140) a validé les trois lots PostgreSQL, le web et le BFF, dont les contrôles de réactivité #105 et #106.

## Recette courte pour le porteur

1. Ouvrir la [console Plateforme](https://drivy.shulker.ch/app/plateforme) avec le compte actuel. Vérifier le tableau de bord, les filtres, la fiche d’une école fictive et ses sections Offre et modules, Contrat et Facturation.
2. Ouvrir l’onglet Écoles et créer un code uniquement pour une fiche de démonstration. Le copier et, si souhaité, entrer le code dans l’app avec un compte d’essai pour retrouver la préparation web.
3. Ouvrir Abonnement avec le compte responsable d’une école fictive. Vérifier les conditions et l’état des documents. Rejouer émission, envoi, règlements et suspension dans l’environnement PostgreSQL et Mailpit de recette.

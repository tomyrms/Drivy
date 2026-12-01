# Mise en service et recette de l'épic R01 (#463)

Préparé le 23 novembre 2026 sur la branche `tomyrms/r01-t11-qualification`, issue de T10 (`60229833`). **Rien de ce document n'a été exécuté.** Aucun test, aucune migration R01 non déployée, aucun aperçu, aucun envoi et aucun déploiement n'ont été lancés pour T11. L'issue reste ouverte tant que la recette ci-dessous n'est pas remplie.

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
| Envoi des factures | Hôte | Rôle membre de `drivy_billing_mailer`, `BILLING_MAIL_DATABASE_URL`, `BILLING_OUTBOX_KEY` (64 caractères hexadécimaux), `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, identifiants SMTP, `BILLING_MAIL_FROM`. `BILLING_MAIL_ENABLED=true` dans l'API et le service uniquement à l'étape 9. |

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

## Recette

Statuts possibles : PASS, FAIL, BLOCKED, NOT_EXECUTED. Prérequis : deux écoles et deux opérateurs synthétiques, une horloge contrôlable, un SHA d'aperçu identifié.

| # | Parcours | Support | Statut |
| --- | --- | --- | --- |
| 1 | Second opérateur : invitation, acceptation, droits, révocation | API, web | NOT_EXECUTED |
| 2 | Code d'ouverture, compte, école, reprise après fermeture et réponse perdue | Runner Apple ou appareil | NOT_EXECUTED |
| 3 | Offre, modules, conditions, essai, début payant | API, web | NOT_EXECUTED |
| 4a | Facture initiale, mensualité, PDF, QR, téléchargement | API, web, lecteur QR | NOT_EXECUTED |
| 4b | Envoi de test | SMTP de test | BLOCKED : aucun SMTP |
| 5 | Paiement partiel, solde, correction, réconciliation école et tableau de bord | API, web | NOT_EXECUTED |
| 6 | Retard, relance, exception, suspension, règlement, réactivation, paiement concurrent | PostgreSQL, horloge | NOT_EXECUTED |
| 7 | Module désactivé puis réactivé, engagement en cours, ancien client | API, iOS | NOT_EXECUTED |
| 8 | Résiliation demandée puis confirmée, arrêt des périodes, documents conservés | API, web, iOS | NOT_EXECUTED |
| 9 | Autorisations et isolation, opérateur distinct des rôles scolaires | PostgreSQL | NOT_EXECUTED |
| 10 | Concurrence, double commande, réponse perdue, fin de mois, reprise des jobs | PostgreSQL | NOT_EXECUTED |
| 11 | Web sur mobile et ordinateur, clavier, lecteur d'écran | Navigateur | NOT_EXECUTED |
| 12 | PDF contrôlé à l'œil, QR décodé et comparé aux exemples SIX | PDF, lecteur QR | NOT_EXECUTED |
| 13 | Migration sur une copie de la base du homelab | PostgreSQL | NOT_EXECUTED |

## Tests automatisés exécutés le 23 novembre 2026

PostgreSQL 17 locale (même image que la CI). Ces résultats ne remplacent aucune ligne de la recette ci-dessus, qui reste à jouer de bout en bout.

- Suites de l'épic R01 : 21 fichiers, 320 tests sur 320 réussis. Premier passage : 39 échecs.
- Suite API complète : 1 471 tests, 1 461 réussis, 8 ignorés, 2 échecs dus à l'absence de Mailpit. Le fichier concerné, rejoué avec Mailpit, réussit ses 64 tests.
- `tsc` de l'API : sans erreur. Contrats de la plateforme régénérés.

Défauts du code corrigés :

- Toute correction de règlement répondait 503 : le contrôle du journal refusait la profondeur des affectations.
- Une demande commerciale déjà tranchée répondait 404 au lieu de 409 `REQUEST_CLOSED`.
- La vue de l'école perdait la cause d'une suspension (impayé ou décision de l'équipe), et son contrat ne la déclarait pas.
- 88 codes d'erreur émis par les routes commerciales manquaient au contrat de la plateforme.

Non exécutés : navigateur, Swift et runner Apple, SMTP réel, migration sur une copie de la base du homelab.

## Points connus avant la recette

- Des tests anciens figent un nombre de tables à RLS forcée, par exemple `capture-observations.integration.test.ts:90` attend 67. Les tables de R01 les feront échouer sans régression réelle : le compteur est à mettre à jour.
- Les droits `MANAGE_OFFERS` et voisins sont déclarés sans être vérifiés par route : tout opérateur actif peut écrire.
- Le code Swift de R01 n'a jamais été compilé.
- Le rappel par courriel avec QR au solde n'est pas réalisé.

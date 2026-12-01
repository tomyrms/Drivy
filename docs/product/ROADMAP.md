# Drivy — Roadmap produit

[← Présentation du projet](../../README.md) · [Organisation du suivi](SETUP.md)

Dernière mise à jour : **1er décembre 2026**.

**Conserver les idées aujourd'hui. Créer les issues lorsqu'elles sont prêtes.**

Cette page est la référence de la vision produit. Chaque grande idée possède une fiche dans [`initiatives/`](initiatives). On peut enrichir, déplacer ou abandonner ces idées sans ouvrir d'epic et sans dépendre de GitHub Projects.

Une initiative n'est ni une fonctionnalité livrée, ni un cahier des charges validé, ni une autorisation de développement. Aucun prix, date de livraison, prestataire ou dispositif juridique n'est fixé par cette roadmap.

## Vue d'ensemble

| ID | Initiative | Maturité | Horizon | Prochaine décision utile |
| --- | --- | --- | --- | --- |
| R01 | [Administration de la plateforme](initiatives/R01-administration-plateforme.md) | En développement | Mise en service à décider | Qualifier les lots restants de [l’epic #452](https://github.com/tomyrms/Drivy/issues/452), puis décider la mise en service. |
| R02 | [Assistance autorisée](initiatives/R02-assistance-autorisee.md) | À étudier | À définir | Cadrer la finalité, les autorisations et les garanties juridiques et de sécurité. |
| R03 | [Modules et offres commerciales](initiatives/R03-modules-et-offres.md) | Cadré | Volet V1 livré dans R01 | Offres/modules par école livrés dans [#452](https://github.com/tomyrms/Drivy/issues/452) ; extensions à préciser. |
| R04 | [Abonnements et facturation SaaS](initiatives/R04-facturation-saas.md) | Cadré | Volet manuel en développement dans R01 | Qualifier factures, PDF/QR et règlements manuels dans [#452](https://github.com/tomyrms/Drivy/issues/452) ; encaissement automatisé différé. |
| R05 | [Site vitrine et commercialisation](initiatives/R05-site-vitrine.md) | Idée | À définir | Définir le public, les preuves et le parcours de demande de démonstration. |
| R06 | [Revue finale de chaque page web](initiatives/R06-revue-finale-web.md) | Idée | Fin du périmètre fonctionnel web | Confirmer la stabilité suffisante, puis revoir chaque page avec Impeccable et Uncodixfy. |
| R07 | [Revue finale de chaque écran Swift](initiatives/R07-revue-finale-swift.md) | Idée | Après R06 validée et stabilisation native | Retrouver le skill personnel « Swift native composant », puis l'utiliser avec Impeccable et Uncodixfy. |
| R08 | [Préférences de signalements liées au profil](initiatives/R08-preferences-signalements-profil.md) | En qualification (déployé le 22/11/2026) | Clôture après l’essai sur appareil | Clore l’[epic #465](https://github.com/tomyrms/Drivy/issues/465) après l’essai du porteur sur iPhone et iPad ([#470](https://github.com/tomyrms/Drivy/issues/470)) : politique de visibilité par école, ordre et classement intelligent par compte. |
| R09 | [Bilan pédagogique IA à partir de l'audio de la leçon](initiatives/R09-bilan-pedagogique-ia-audio.md) | Idée | Très long terme | Cadrage produit et confidentialité, avant toute étude technique. |
| R10 | [Gestion financière des cours et des leçons](initiatives/R10-gestion-financiere-cours-lecons.md) | Idée | À définir | Valider le périmètre avec les écoles : paiements, packs, remboursements. |
| R11 | [Revue complète du modèle de données avant production](initiatives/R11-revue-modele-donnees.md) | Idée | Après stabilisation fonctionnelle, avant production durable | Auditer le schéma réel, les invariants, migrations, performances et risques de données. |

**R01–R11 sont des identifiants de vision produit**, pas des numéros d'issues ni les anciens lots R01–R25 de la refonte #311. R06 et R07 sont des intentions approuvées à conserver pour la fin du chantier, pas des développements à lancer maintenant.

## R01 — Administration de la plateforme Drivy

Un espace réservé à l'exploitant pour gérer les auto-écoles clientes, leurs offres, leurs modules et leur relation commerciale avec Drivy.

**Cadrage validé le 11 novembre 2026 : [epic #452](https://github.com/tomyrms/Drivy/issues/452) et 11 sous-tâches.** Codes copiés et transmis manuellement, deux opérateurs, écoles/offres/modules, initial + mensuel, essais/remises, PDF/QR, règlements manuels, résiliation confirmée, relances et suspension configurable.

L’accès commercial ne donne pas automatiquement accès aux élèves, trajets ou messages. Le revenu de Drivy reste distinct du chiffre d’affaires d’une école. Au 1er décembre 2026, le code des onze lots est sur `master` : les quatre premiers sont terminés et la console des opérateurs est en service sur le homelab ; les autres restent à qualifier et aucun traitement facturant n’est activé.

**Fiche : [Administration de la plateforme](initiatives/R01-administration-plateforme.md).**

## R02 — Accès d'assistance autorisé

Aider une école dans son contexte avec une autorisation explicite, limitée et révocable, sans accès permanent par défaut à ses données.

À étudier avant développement : finalité, personne habilitée, périmètre, durée, journal d'accès, responsabilités, information et cadre applicable. L'accord de l'école ne suffit pas à lui seul à qualifier toute l'opération. Pas d'usurpation invisible ni de contournement du chiffrement de bout en bout.

**Fiche : [Assistance autorisée](initiatives/R02-assistance-autorisee.md).**

## R03 — Application modulaire et offres commerciales

Permettre aux écoles de choisir une offre adaptée à leurs besoins, notamment sans messagerie ou sans cours collectifs lorsqu'elles ne les utilisent pas.

Le premier périmètre d’offres/modules par école est livré dans [#452](https://github.com/tomyrms/Drivy/issues/452) par #455 et #456. Socle, droits commerciaux, choix de l’école et permissions restent distincts. Les engagements et l’historique sont conservés lors d’une transition ; les formules et prix restent configurables.

**Fiche : [Modules et offres](initiatives/R03-modules-et-offres.md).**

## R04 — Abonnements et facturation SaaS de Drivy

Gérer les abonnements que les écoles paient à Drivy : factures, règlement confirmé, renouvellement, changement d'offre et incidents.

Le volet retenu dans [#452](https://github.com/tomyrms/Drivy/issues/452) comprend un montant initial unique, une mensualité par école, remises/essais, PDF avec QR suisse et confirmation manuelle des règlements. L’école consulte ses documents et demande une résiliation confirmée par l’opérateur. Relances et suspension sont configurables ; l’encaissement automatique reste différé. Les paiements élèves → école restent R10.

**Fiche : [Facturation SaaS](initiatives/R04-facturation-saas.md).**

## R05 — Site vitrine et commercialisation

Présenter publiquement Drivy, ses usages et les fonctionnalités réellement disponibles, puis permettre à une auto-école de demander une démonstration.

À cadrer : public, langues, contenus, captures autorisées, contact et offres commerciales. Une présentation avec demande de démo peut précéder la facturation automatisée. L'essai gratuit avec quelques vrais élèves reste une hypothèse à étudier, pas une offre déjà décidée.

**Fiche : [Site vitrine](initiatives/R05-site-vitrine.md).**

## R06 — Revue finale de chaque page web

Quand les fonctionnalités du périmètre retenu sont quasiment terminées et stabilisées, revoir chaque page et sous-vue du portail et de la web app mobile avec **Impeccable et Uncodixfy**, tous les deux. Installer les outils manquants au moment du lancement, vérifier leur chargement dans chaque agent et documenter leur usage réel.

Affiner espacements, alignements, hiérarchie, densité, typographie, micro-interactions et compositions trop génériques. Conserver la refonte récente, shadcn, la DA Drivy et les fonctions existantes ; partir de la dernière version effectivement intégrée, pas de l'ancien master ni d'un inventaire figé. Inclure les futures pages de tableau de bord et statistiques lorsqu'elles seront livrées.

**Fiche : [Revue finale web](initiatives/R06-revue-finale-web.md).** Aucune issue créée pour cette intention ; l'ancien lot #340 reste annulé.

## R07 — Revue finale de chaque écran Swift

Après la revue web R06 terminée et validée, et lorsque le périmètre natif est suffisamment stable, appliquer le même travail écran par écran à l'application **Swift/SwiftUI sur iPhone et iPad**.

Utiliser **Impeccable + Uncodixfy + « Swift native composant »**, le skill personnel créé par Tomas. Retrouver le vrai skill et installer/charger ce qui manque au lancement ; ne pas inventer son contenu ni le remplacer par un outil au nom voisin. Adapter les grilles aux conventions Apple, sans transposer des composants web dans le natif.

**Fiche : [Revue finale Swift](initiatives/R07-revue-finale-swift.md).** Aucune issue créée pour cette intention ; pas de lancement en parallèle de la revue web.

## R08 — Préférences de signalements liées au profil

**Cadrage validé le 11 novembre 2026 ; suivi dans l’[epic #465](https://github.com/tomyrms/Drivy/issues/465) et ses cinq tâches.**

Chaque moniteur et administrateur conserve avec son compte son ordre manuel, son activation du classement intelligent et son apprentissage, entre les écoles et les appareils. L’administrateur de chaque école choisit si la visibilité des signalements est imposée par l’école ou personnalisable par chacun. La visibilité personnelle reste mémorisée lorsqu’une école impose sa propre liste.

Les réglages personnels sont accessibles dans Profil → Paramètres → Signalements sur iPhone/iPad et Mon compte → Préférences → Signalements sur le web. Le réglage scolaire distinct porte sur la politique et les valeurs de référence. Le premier usage reprend les références de l’école ; la réinitialisation de présentation et la remise à zéro de l’apprentissage sont des actions séparées.

**Fiche : [Préférences de signalements liées au profil](initiatives/R08-preferences-signalements-profil.md).** Les tickets décrivent les droits, la migration, les transitions et les critères de qualification ; leur création ne signifie pas que la fonctionnalité est livrée.

**État au 1er décembre 2026.** Le modèle hybride est fusionné et déployé : la politique et la référence appartiennent à l’école, les préférences au compte. Les neuf scénarios de qualification ont leur preuve ou leur limite dans la [note #470](../implementation/r08-qualification-470-20261201.md). Restent les essais du porteur sur appareil et la fusion de #469.

## R09 — Bilan pédagogique IA à partir de l'audio de la leçon

Idée premium à très long terme : sur activation volontaire, conserver les échanges audio de la leçon, les transcrire, puis préparer un brouillon de bilan pédagogique que le moniteur relit, corrige et valide. Aucune publication ni évaluation automatique.

Le consentement explicite des personnes enregistrées, la conservation, l'hébergement, les mineurs et la fiabilité de l'IA sont à cadrer avant tout essai réel.

**Fiche : [Bilan pédagogique IA à partir de l'audio de la leçon](initiatives/R09-bilan-pedagogique-ia-audio.md).** Reprend l'ancienne issue #63, fermée au profit de cette fiche. Aucune issue créée automatiquement depuis cette idée.

## R10 — Gestion financière des cours et des leçons

Une gestion financière intégrée entre l'école et ses élèves, cohérente entre cours collectifs et leçons : paiement en ligne ou sur place, acomptes, packs, reçus, remboursements et régularisations. Aujourd'hui, tout se règle sur place et Drivy ne garde que le statut saisi à la main (#81).

Un paiement ne valide jamais une présence ni un accomplissement, et rien n'est affiché comme remboursé sans confirmation réelle. Distinct de R04, qui concerne ce que Drivy facture aux écoles.

**Fiche : [Gestion financière des cours et des leçons](initiatives/R10-gestion-financiere-cours-lecons.md).** Reprend l'ancienne issue #45, fermée au profit de cette fiche. Aucune issue créée automatiquement depuis cette idée.

## R11 — Revue complète du modèle de données avant production

Quand les fonctionnalités principales de Drivy seront quasiment terminées et stabilisées, effectuer une **revue globale du modèle de données** avant la mise en production durable.

L’audit doit couvrir la structure du schéma, les relations et contraintes, l’isolation multi-tenant, le versionnement et l’historique, les données redondantes ou dérivées, les migrations, l’intégrité transactionnelle, les performances, la conservation des données et les risques de bugs ou de dette structurelle. Les changements ne sont retenus que s’ils répondent à un problème ou un risque démontré.

**Fiche : [Revue complète du modèle de données avant production](initiatives/R11-revue-modele-donnees.md).** Aucune issue créée automatiquement depuis cette idée.

## Ordre de réflexion proposé

**Maintenant :** poursuivre et stabiliser le périmètre déjà autorisé. Examiner le code récent, les PR et les preuves avant d'assimiler une issue ouverte à une fonctionnalité absente. Le tableau de bord et les statistiques de l'auto-école ont leur suivi de réalisation dans [l'epic #373](https://github.com/tomyrms/Drivy/issues/373), distinct des idées différées.

**Périmètre commercial cadré le 11 novembre :** [#452](https://github.com/tomyrms/Drivy/issues/452) réunit R01 et les parties de R03/R04 retenues par le porteur. Les quatre premiers lots sont terminés ; qualifier les suivants dans l’ordre de l’epic avant toute mise en service. L’assistance R02 reste séparée.

**Extensions ultérieures :** encaissement automatisé de R04 et présentation commerciale R05, sur les offres réellement livrées. Le contenu du site vitrine peut avancer sans attendre un système de paiement automatique.

L'ordre commercial R01–R05 est une proposition de dépendances, pas un calendrier approuvé ; hors du périmètre de #452, leurs horizons restent « À définir ». **Avant la production durable, R11 prévoit une revue complète du modèle de données une fois le périmètre fonctionnel stabilisé. Pour la finition globale, l'ordre demandé est explicite : périmètre fonctionnel quasiment terminé → R06 web → validation de R06 → R07 Swift.** Définir le périmètre de la version avec le porteur au lancement, sans attendre indéfiniment toutes les idées à très long terme. Les corrections urgentes de sécurité ou de fonctionnement ne sont pas reportées à ces revues.

## De l'idée à la réalisation

| Maturité | Signification | Issue nécessaire ? |
| --- | --- | --- |
| **Idée** | Intention conservée, avec son contexte. | Non. |
| **À étudier** | Questions produit, technique, juridique ou sécurité à éclaircir. | Non, pas automatiquement. |
| **Cadré** | Objectif, limites et décisions principales documentés. | Pas encore obligatoire. |
| **Prêt à découper** | Le porteur a validé le lancement et le périmètre. | L'epic peut être créée. |
| **En développement** | Les tickets autorisés sont suivis avec leurs preuves. | Oui, avec les liens vers l'epic et les PR. |

Pour ajouter une idée, créer une fiche et une ligne dans le tableau. Décrire l'objectif, les questions ouvertes, les limites et la prochaine décision utile. Ne pas imposer dès maintenant des fichiers à modifier ou une architecture conçue pour un code qui aura évolué.

Pour lancer un sujet, relire la fiche avec le porteur, vérifier l'existant, décider ce qui entre dans le lot, puis créer les issues. Mettre ensuite le lien de l'epic dans la fiche plutôt que dupliquer tous ses tickets dans cette roadmap.

## Sources de vérité et suivi

- **Vision future :** cette roadmap et ses fiches.
- **Travail autorisé :** les [issues du dépôt](https://github.com/tomyrms/Drivy/issues), leurs décisions et les PR.
- **Réalisation et qualification :** le [suivi d'implémentation](../implementation/STATUS.md) et les preuves associées au commit.
- **Kanban facultatif :** le [Project privé n°2](https://github.com/users/tomyrms/projects/2), conservé comme vue de travail. Il n'est pas nécessaire pour lire ou modifier les idées en fichiers.

Le Project et ces fichiers ne sont **pas synchronisés automatiquement**. La création et l'état du Project ont été vérifiés par API le 30 octobre 2026 ; cette organisation documentaire n'en modifie ni les cartes ni les vues. **R06 à R11 sont ajoutées aux fichiers de roadmap uniquement, pas aux brouillons du Project.** Voir [SETUP.md](SETUP.md).

Le dépôt est public : les documents suivis y sont publics également. Garder les secrets, données personnelles et informations commerciales confidentielles dans un espace privé autorisé, pas dans ces fiches.

## Consignes aux agents

Ne pas développer automatiquement les initiatives R01–R11, ni les convertir en issues sans décision du porteur. Le périmètre R01 et les volets R03/R04 validés le 11 novembre ont déjà leur suivi dans [#452](https://github.com/tomyrms/Drivy/issues/452) : ne pas recréer ces tickets. Les anciennes issues #63 et #45 sont devenues R09 et R10.

Ne pas rouvrir le lot de finition annulé **#340, #341–#346 et #348–#369**. R06/R07 conservent la demande de revue globale pour plus tard, sans annuler cette décision ni recréer ses tickets maintenant. Ne pas lancer une nouvelle refonte graphique au prétexte d'organiser la roadmap.

Pour le web, partir de la version récente issue de **#311**, désormais intégrée dans `master` par la [PR #347](https://github.com/tomyrms/Drivy/pull/347). Vérifier le commit réellement utilisé et ses corrections. Cette roadmap n'est pas un audit des fonctionnalités manquantes ni une autorisation de déploiement.

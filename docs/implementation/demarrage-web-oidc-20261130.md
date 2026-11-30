# Démarrage du web sans abandon quand Keycloak tarde (30 novembre 2026)

## Incident

Le 26 novembre 2026, après un arrêt brutal de l'hôte Proxmox, `drivy-refonte-web` (CT114) a lancé sa découverte OIDC sur l'issuer public (`https://drivy.shulker.ch/identity/realms/drivy`) avant que Keycloak réponde. Le processus sortait en code 1 à chaque échec. Trois échecs en 48 s ont atteint `StartLimitBurst=3` sur `StartLimitIntervalSec=120` : systemd a abandonné l'unité et `/app` a répondu 502 jusqu'au 30 novembre.

## Correctif

- `apps/web/server/identity-startup.ts` : `connectIdentityProvider` réessaie la découverte sans limite de nombre. Délai doublé à chaque échec, plafonné : 1, 2, 4, 8, 16, puis 30 s. Chaque échec écrit une ligne sur stderr (journal) : origine de l'issuer, numéro d'essai, nature de l'échec (`fournisseur injoignable` pour réseau, délai ou 5xx ; `réponse refusée` avec le code OAuth sinon), délai avant le prochain essai. Ni URL complète, ni message brut, ni secret. Une ligne confirme la réussite après plusieurs essais.
- `apps/web/server/main.ts` : le web n'écoute qu'une fois le fournisseur découvert, jamais avec une configuration incomplète. Une configuration privée invalide sort toujours en code 1 immédiatement. SIGTERM ou SIGINT pendant l'attente l'interrompt et sort en 0 (`systemctl stop` reste immédiat).
- `infra/deploy/drivy-refonte-web.service` : `StartLimitIntervalSec=0` (plus d'abandon), `StartLimitBurst` retiré, `RestartSec=15`. Keycloak tourne sur le même CT : `After=` et `Wants=drivy-refonte-identity.service`, pas `Requires=` (un arrêt de l'identité n'arrête pas le web). Keycloak est `Type=simple` : l'ordre ne garantit pas qu'il réponde, la boucle de `main.ts` reste la vraie garde.

## Tests

- `apps/web/test/identity-startup.test.ts` : délais croissants et plafonnés ; Keycloak injoignable six fois puis disponible ; refus nommé sans recopier le message ; arrêt demandé pendant l'attente ; vrai serveur HTTP local qui coupe la connexion, répond 503 puis 404, puis sert la découverte : le fournisseur obtenu construit une URL d'autorisation.
- `infra/deploy/test_web_service_unit.py`, ajouté à `scripts/qualification/run-python-tests.py` : unité jamais abandonnée, `RestartSec=15`, ordre après l'identité sans en dépendre, dépendance à l'ingress et point d'entrée inchangés, fins de ligne Unix.

## Procédure de déploiement sur CT114 (en attente de l'accord du porteur)

Rien n'est déployé par cette branche. Depuis `root@192.168.1.106`, `<sha>` = commit fusionné sur `master`, `<sha8>` ses huit premiers caractères. Aucune migration dans ce changement.

1. **Sauvegarde (CT113, avant tout)** :
   `pct exec 113 -- sh -c 'umask 077 && runuser -u postgres -- pg_dump -Fc drivy_refonte > /root/drivy_refonte-before-<sha8>-<horodatage UTC>.dump'`,
   puis `pg_restore --list` et `pg_restore --file=/dev/null` sur l'archive, `sha256sum`, copie privée sous `.local/backups/`. Ne rien continuer si l'archive est petite ou illisible.
2. **Release** : déployer `<sha>` comme les releases précédentes (copie de `.local/deploy-20261122.py` : nouveau SHA, sans `--bootstrap-operators`, migrations attendues inchangées). L'installeur compile `apps/web/dist/server` et bascule `current` ; il ne touche pas aux unités.
3. **Unité** (non copiée par l'installeur de release) :
   `pct exec 114 -- cp -p /etc/systemd/system/drivy-refonte-web.service /root/drivy-refonte-web.service.before-<sha8>`
   `pct exec 114 -- install -m 0644 -o root -g root /opt/drivy-refonte/releases/<sha>/infra/deploy/drivy-refonte-web.service /etc/systemd/system/drivy-refonte-web.service`
4. **Drop-ins** : `pct exec 114 -- systemctl cat drivy-refonte-web`. Aucun fichier de `drivy-refonte-web.service.d/` ne doit redéfinir `StartLimitIntervalSec`, `StartLimitBurst`, `RestartSec` ni `WorkingDirectory` ; sinon le retirer en le gardant sous `/root`.
5. **Activation** : `pct exec 114 -- systemd-analyze verify drivy-refonte-web.service`, puis `systemctl daemon-reload`, `systemctl reset-failed drivy-refonte-web`, `systemctl restart drivy-refonte-web`.
6. **Vérification** :
   - `systemctl show drivy-refonte-web -p StartLimitIntervalUSec -p StartLimitBurst -p RestartUSec -p After -p Wants` : `StartLimitIntervalUSec=0`, `RestartUSec=15s`, `drivy-refonte-identity.service` dans `After` et `Wants`.
   - `journalctl -u drivy-refonte-web -n 20` : `Drivy web prêt.` ; `curl -sf http://192.168.1.153:3002/app/` puis `https://drivy.shulker.ch/app/` en 200 ; connexion d'un compte d'essai.
7. **Essai de reprise (facultatif, coupe la connexion une minute, accord à part)** : `systemctl stop drivy-refonte-identity`, `systemctl restart drivy-refonte-web`, constater les lignes « Découverte OIDC impossible … nouvel essai dans … » et l'unité toujours `activating`/`active` ; `systemctl start drivy-refonte-identity` ; constater « Fournisseur d'identité joint après N essais. » puis « Drivy web prêt. ».
8. **Retour arrière** : remettre `/root/drivy-refonte-web.service.before-<sha8>` dans `/etc/systemd/system/drivy-refonte-web.service`, `daemon-reload`, retour de release par le script de déploiement (`--rollback`), `restart drivy-refonte-web`. La base n'est pas concernée.

## Non vérifié

Comportement réel sur CT114 après une coupure de l'hôte ; `systemd-analyze verify` (pas de systemd sur le poste Windows).

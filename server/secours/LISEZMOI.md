# Secours automatique Pi → VPS

Le Pi (maison) est le serveur. Le VPS garde une copie à jour et prend le relais si le Pi ne répond plus.

## Fonctionnement
- **Copie continue** : la base PostgreSQL du VPS est une réplique en direct de celle du Pi (réplication par
  le tunnel WireGuard, via un petit relais `secours-pg-relais` sur 10.77.0.x:5432). Photos, configurations et
  volumes (MCP, déployeur, cloud) sont recopiés toutes les 2 min. Les images Docker du VPS sont les mêmes
  versions que celles du Pi (version amd64), mises à jour toutes les 6 h.
- **Bascule** : si le Pi est injoignable par le tunnel ET par l'adresse publique pendant 5 min (et que le VPS,
  lui, a Internet), le VPS : passe en rôle `vps` (génération +1), active sa base, démarre la pile (sans
  Messenger/Instagram ni le lecteur de photos), fait pointer DuckDNS vers lui. Même adresse pour l'appli,
  les notifications et le web (le VPS écoute aussi sur 33443 avec une copie du certificat du Pi).
- **Pas deux serveurs actifs** : au démarrage du Pi, rien ne se relance seul (`boot-passif`) ; la garde
  demande au VPS qui est en charge, ou regarde le DNS. Sans Internet pendant 2 min, le Pi coupe ses
  passerelles en attendant de savoir. Le script DuckDNS du Pi ne tourne que si `/run/secours/actif` existe.
- **Retour** : quand le VPS est en charge, le Pi recopie la base du VPS (l'ancienne est archivée dans
  `/root/secours-ancien/`). Quand le Pi est stable 15 min : arrêt de la pile VPS, dernières photos vers le
  Pi, attente que la copie ait tout rattrapé, rôle `pi`, le Pi active sa base et repart, DuckDNS revient
  à la maison. Si le Pi ne repart pas en 5 min, le VPS reprend.
- **Filet** : si la garde du Pi est en panne 10 min après un démarrage et que le DNS ne pointe pas vers le
  VPS, la pile repart comme avant.

## Commandes
`python3 /usr/local/lib/secours/secours.py etat|copie|images|reseed|export` ; journal `/var/log/secours.log`.
Désactiver : `systemctl disable --now secours-vigie` (VPS) ou `secours-garde secours-filet.timer` (Pi) et
supprimer `/etc/systemd/system/docker.service.d/secours-boot-passif.conf`.

## Limites connues
- Messenger/Instagram en pause pendant le secours (IP de serveur = risque de blocage Meta).
- Le connecteur Claude (Tailscale Funnel sur le Pi) ne répond pas pendant le secours.
- Jusqu'à ~2 min de photos et quelques secondes de messages peuvent manquer si le Pi tombe d'un coup.
- Liens Cloud ou jetons MCP créés pendant le secours ne reviennent pas sur le Pi.

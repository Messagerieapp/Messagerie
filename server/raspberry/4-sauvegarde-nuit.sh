#!/usr/bin/env bash
# Chaque nuit : base complète + photos du Pi vers le VPS (hors de la maison). 7 jours gardés.
set -euo pipefail
VPS=${VPS:-root@10.77.0.1}; P=/root/messagerie-unifiee; D=/root/sauvegardes-pi; mkdir -p $D
f=$D/base-$(date +%F).sql.gz
docker exec "$(docker ps -qf name=postgres)" pg_dumpall -U synapse | gzip > "$f"
ls -1t $D/base-*.sql.gz | tail -n +4 | xargs -r rm -f   # 3 copies sur le Pi
ssh -o BatchMode=yes $VPS "mkdir -p $D/medias"
rsync -a "$f" "$VPS:$D/"
rsync -aH --delete $P/synapse/media_store/ "$VPS:$D/medias/"
rsync -aH --delete --exclude 'synapse/media_store' --exclude 'app-web*' $P/ "$VPS:$D/config/"
ssh $VPS "ls -1t $D/base-*.sql.gz | tail -n +8 | xargs -r rm -f"

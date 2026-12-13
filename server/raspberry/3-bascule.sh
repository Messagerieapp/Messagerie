#!/usr/bin/env bash
# Déménage le serveur Messagerie du VPS vers le Pi. À lancer en root SUR LE PI, tunnel actif.
#   bash 3-bascule.sh copie     → copie à chaud, le VPS continue de tourner (rejouable)
#   bash 3-bascule.sh bascule   → coupure ~20-30 min : arrêt VPS, copie finale, démarrage Pi, aiguillage
#   bash 3-bascule.sh retour    → retour arrière vers le VPS (avec les messages arrivés sur le Pi)
# Règle d'or : jamais les deux serveurs allumés en même temps.
set -euo pipefail
VPS=${VPS:-root@10.77.0.1}
DIRS=${DIRS:-"messagerie-unifiee mcp-server deployeur"}
PROJ=messagerie-unifiee
ICI=$(cd "$(dirname "$0")" && pwd)
LOG=/root/bascule-$(date +%Y%m%d-%H%M).log
exec > >(tee -a "$LOG") 2>&1
ssh_vps() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$VPS" "$@"; }
etape() { echo; echo "== $(date +%H:%M:%S) $*"; }

copie() {
  etape "Copie à chaud des dossiers ($DIRS)"
  for d in $DIRS; do
    ssh_vps "test -d /root/$d" || { echo "  (pas de /root/$d sur le VPS, ignoré)"; continue; }
    rsync -aH --numeric-ids --delete --info=stats1 \
      --exclude 'app-web-ancien*' --exclude 'backups-*' --exclude '*.tgz' \
      "$VPS:/root/$d/" "/root/$d/"
  done
}

images() {
  etape "Images pour le Pi (arm64)"
  cd /root/$PROJ
  local cmd; cmd=$(cat vps/.compose-cmd)
  # Les passerelles sont figées sur une empreinte de l'image Intel/AMD : on garde la même version si
  # elle existe pour le Pi, sinon on prend la dernière (le nom de l'image reste le même).
  for img in $($cmd config --images | grep '@sha256:' || true); do
    if ! docker pull -q "$img" >/dev/null 2>&1; then
      base=${img%@*}; tag=latest
      echo "  $img indisponible pour le Pi → $base:$tag"
      grep -rl "$img" docker-compose.yml vps/*.yml | xargs sed -i "s#$img#$base:$tag#"
    fi
  done
  $cmd pull -q --ignore-buildable
  $cmd build -q 2>/dev/null || true
}

volumes_vps() {  # copie des volumes nommés hors base (mcp-data, deploy-data…)
  for v in $(ssh_vps "docker volume ls -q" | grep -E 'mcp-data|deploy-data' || true); do
    etape "Volume $v"
    docker volume create "$v" >/dev/null
    ssh_vps "docker run --rm -v $v:/v alpine tar -C /v -cf - ." | docker run --rm -i -v "$v":/v alpine tar -C /v -xf -
  done
}

projets() { ssh_vps "docker ps -a --format '{{.Label \"com.docker.compose.project\"}}'" | sort -u | grep -E "$(echo $DIRS | tr ' ' '|')" || true; }

bascule() {
  [ -f /root/$PROJ/vps/.compose-cmd ] || copie
  images
  etape "Vérification du tunnel et de l'espace disque"
  ssh_vps true; df -h / | tail -1
  etape "COUPURE : arrêt des passerelles et services du VPS (la base reste allumée)"
  for p in $(projets); do
    ssh_vps "ids=\$(docker ps -q --filter label=com.docker.compose.project=$p); [ -n \"\$ids\" ] && docker update --restart=no \$ids >/dev/null; \
      docker ps -q --filter label=com.docker.compose.project=$p | xargs -r docker inspect --format '{{.Name}}' | grep -v postgres | xargs -r docker stop -t 30 >/dev/null"
  done
  etape "Sauvegarde complète de la base (toutes les bases)"
  ssh_vps "docker exec \$(docker ps -qf name=postgres) pg_dumpall -U synapse" | gzip > /root/bascule.sql.gz
  zcat /root/bascule.sql.gz | tail -3 | grep -q 'dump complete' || { echo "SAUVEGARDE INCOMPLÈTE, on arrête. Lancer : bash 3-bascule.sh retour"; exit 1; }
  cp /root/bascule.sql.gz /root/bascule-$(date +%Y%m%d-%H%M).sql.gz
  ssh_vps "docker stop \$(docker ps -qf name=postgres)" >/dev/null
  volumes_vps
  copie
  etape "Messenger/Instagram : plus besoin du relais, le Pi est déjà à la maison"
  for b in meta instagram; do
    f=/root/$PROJ/bridges/$b/config.yaml
    [ -f "$f" ] && sed -i -E '/^proxy:/,/^[^ ]/ s#^( +url:).*#\1 null#' "$f"
  done
  etape "Démarrage sur le Pi"
  docker network inspect root_default >/dev/null 2>&1 || docker network create root_default
  docker compose -f "$ICI/pi/traefik-pi.yml" -p aiguilleur up -d
  cd /root/$PROJ; local cmd; cmd=$(cat vps/.compose-cmd)
  docker volume rm ${PROJ}_pgdata >/dev/null 2>&1 || true
  $cmd up -d postgres
  until [ "$(docker inspect -f '{{.State.Health.Status}}' $($cmd ps -q postgres))" = healthy ]; do sleep 2; done
  etape "Restauration de la base"
  zcat /root/bascule.sql.gz | $cmd exec -T postgres psql -q -U synapse -d postgres -v ON_ERROR_STOP=0 2>&1 | grep -v 'already exists' | tail -5 || true
  $cmd up -d synapse
  until $cmd exec -T synapse curl -fsS http://localhost:8008/health >/dev/null 2>&1; do sleep 3; done
  $cmd up -d
  for d in mcp-server deployeur; do [ -f /root/$d/docker-compose*.yml ] && (cd /root/$d && docker compose up -d --build) || true; done
  verifier || { echo "Vérification échouée : le VPS n'est PAS aiguillé. Lancer : bash 3-bascule.sh retour"; exit 1; }
  etape "Aiguillage : le VPS renvoie vers le Pi"
  ssh_vps "cd /root/porte-pi && docker compose --env-file /root/messagerie-unifiee/.env -f porte-pi.yml up -d"
  sleep 5
  ssh_vps "curl -fsS https://\$(grep ^DOMAIN= /root/messagerie-unifiee/.env | cut -d= -f2)/_matrix/client/versions >/dev/null" \
    && echo "BASCULE RÉUSSIE." || echo "ATTENTION : l'adresse publique ne répond pas encore."
  installer_sauvegarde
}

verifier() {
  etape "Vérifications par le tunnel"
  local h; h=$(grep ^DOMAIN= /root/$PROJ/.env | cut -d= -f2); local ok=0
  for p in /_matrix/client/versions /app/version.json /.well-known/matrix/client /_deploy/v1/health; do
    c=$(curl -sk -o /dev/null -w '%{http_code}' --resolve "$h:8443:10.77.0.2" "https://$h:8443$p")
    echo "  $p → $c"; [ "$c" = 200 ] || ok=1
  done
  for b in whatsapp gmessages meta instagram signal slack twitter bluesky linkedin; do
    c=$(curl -sk -o /dev/null -w '%{http_code}' --resolve "$h:8443:10.77.0.2" "https://$h:8443/_bridge/$b/_matrix/provision/v3/whoami")
    echo "  passerelle $b → $c (401 = vivante)"
  done
  return $ok
}

installer_sauvegarde() {
  etape "Sauvegarde de nuit vers le VPS (03:30, 7 jours gardés)"
  install -m 755 "$ICI/4-sauvegarde-nuit.sh" /usr/local/bin/sauvegarde-nuit
  printf '[Unit]\nDescription=Sauvegarde Messagerie vers le VPS\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/sauvegarde-nuit\n' > /etc/systemd/system/sauvegarde-nuit.service
  printf '[Timer]\nOnCalendar=*-*-* 03:30\nPersistent=true\n[Install]\nWantedBy=timers.target\n' > /etc/systemd/system/sauvegarde-nuit.timer
  systemctl daemon-reload; systemctl enable --now sauvegarde-nuit.timer
}

retour() {
  etape "RETOUR ARRIÈRE vers le VPS"
  ssh_vps "cd /root/porte-pi && docker compose -f porte-pi.yml down" || true
  cd /root/$PROJ; local cmd; cmd=$(cat vps/.compose-cmd)
  if docker ps -q --filter label=com.docker.compose.project=$PROJ | grep -q .; then
    docker ps -q --filter label=com.docker.compose.project=$PROJ | xargs docker inspect --format '{{.Name}}' | grep -v postgres | xargs -r docker stop -t 30 >/dev/null
    $cmd exec -T postgres pg_dumpall -U synapse | gzip > /root/retour.sql.gz
    $cmd down; for d in mcp-server deployeur; do (cd /root/$d 2>/dev/null && docker compose down) || true; done
    ssh_vps "docker start \$(docker ps -aqf name=postgres)" >/dev/null; sleep 8
    zcat /root/retour.sql.gz | sed 's/^CREATE DATABASE/-- &/' | \
      ssh_vps "docker exec -i \$(docker ps -qf name=postgres) psql -q -U synapse -d postgres" >/dev/null 2>&1 || true
    rsync -aH --numeric-ids /root/$PROJ/synapse/media_store/ "$VPS:/root/$PROJ/synapse/media_store/"
  fi
  ssh_vps "cd /root/$PROJ && \$(cat vps/.compose-cmd) up -d && docker update --restart=unless-stopped \$(docker ps -q --filter label=com.docker.compose.project=$PROJ) >/dev/null; \
    for d in mcp-server deployeur; do [ -d /root/\$d ] && (cd /root/\$d && docker compose up -d); done"
  echo "Le VPS a repris la main."
}

case "${1:-}" in copie) copie; images ;; bascule) bascule ;; retour) retour ;; verifier) verifier ;;
  *) echo "usage: $0 copie|bascule|retour|verifier"; exit 1 ;; esac

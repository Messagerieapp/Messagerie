#!/usr/bin/env bash
# À lancer en root SUR LE PI, depuis ce dossier. Rejouable. Ne coupe rien.
# Prérequis : /etc/secours/config.json (cote=pi) et /etc/secours/repl-pass déjà en place.
set -uo pipefail
ICI=$(cd "$(dirname "$0")" && pwd)
D=$(date +%Y%m%d-%H%M)
install -d -m 700 /etc/secours /var/lib/secours /usr/local/lib/secours
install -m 755 "$ICI/secours.py" /usr/local/lib/secours/secours.py
test -s /etc/secours/repl-pass || { umask 077; openssl rand -hex 24 > /etc/secours/repl-pass; }
chmod 600 /etc/secours/repl-pass
PASS=$(cat /etc/secours/repl-pass)
PG=$(docker ps -qf label=com.docker.compose.service=postgres | head -1)
U=$(python3 -c 'import json;print(json.load(open("/etc/secours/config.json")).get("pg_user","synapse"))')
echo "== Base : utilisateur de réplication + réglages"
docker exec -i "$PG" psql -U "$U" -d postgres -v ON_ERROR_STOP=1 <<SQL
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='replicateur') THEN
    CREATE ROLE replicateur WITH REPLICATION LOGIN PASSWORD '$PASS';
  ELSE ALTER ROLE replicateur WITH REPLICATION LOGIN PASSWORD '$PASS'; END IF;
END \$\$;
ALTER SYSTEM SET max_slot_wal_keep_size = '10GB';
ALTER SYSTEM SET wal_keep_size = '1GB';
SQL
HBA=$(docker exec "$PG" psql -U "$U" -d postgres -tAc 'show hba_file')
docker exec "$PG" grep -q 'replication replicateur' "$HBA" || {
  # copie faite en tant que postgres (un fichier root illisible dans les données fait échouer pg_basebackup)
  docker exec -u postgres "$PG" cp "$HBA" "$HBA.avant-secours-$D"
  docker exec "$PG" sh -c "echo 'host replication replicateur 0.0.0.0/0 scram-sha-256' >> '$HBA'"; }
docker exec "$PG" psql -U "$U" -d postgres -tAc 'select pg_reload_conf()'
echo "== Services"
install -m 644 "$ICI/systemd/secours-garde.service" "$ICI/systemd/secours-filet.service" "$ICI/systemd/secours-filet.timer" /etc/systemd/system/
install -d /etc/systemd/system/docker.service.d
install -m 644 "$ICI/systemd/docker-boot-passif.conf" /etc/systemd/system/docker.service.d/secours-boot-passif.conf
systemctl daemon-reload
systemctl enable --now secours-garde.service secours-filet.timer
echo "OK. Reste (manuel, voir LISEZMOI) : garde sur le script DuckDNS, clés du VPS dans authorized_keys."

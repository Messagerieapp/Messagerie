#!/usr/bin/env bash
# À lancer en root SUR LE VPS, depuis ce dossier. Rejouable. N'active PAS la vigie (dernière étape, à la main).
# Prérequis : /etc/secours/config.json (cote=vps), repl-pass (même que le Pi), duckdns-token, env-vps.
set -uo pipefail
ICI=$(cd "$(dirname "$0")" && pwd)
install -d -m 700 /etc/secours /var/lib/secours /usr/local/lib/secours /root/secours
install -m 755 "$ICI/secours.py" /usr/local/lib/secours/secours.py
chmod 600 /etc/secours/* 2>/dev/null
for k in secours_lecture secours_media; do
  test -f /root/.ssh/$k || ssh-keygen -q -t ed25519 -N '' -C "$k-vps" -f /root/.ssh/$k
done
test -d /root/messagerie-unifiee.avant-secours || cp -a /root/messagerie-unifiee /root/messagerie-unifiee.avant-secours
install -m 644 "$ICI/systemd/secours-vigie.service" /etc/systemd/system/
systemctl daemon-reload
echo "Clés à autoriser sur le Pi (/root/.ssh/authorized_keys) :"
echo "from=\"10.77.0.1\",restrict,command=\"rrsync -ro /root\" $(cat /root/.ssh/secours_lecture.pub)"
echo "from=\"10.77.0.1\",restrict,command=\"rrsync /root/messagerie-unifiee/synapse/media_store\" $(cat /root/.ssh/secours_media.pub)"
echo "Puis : python3 /usr/local/lib/secours/secours.py copie ; ... images ; ... reseed ; systemctl enable --now secours-vigie"

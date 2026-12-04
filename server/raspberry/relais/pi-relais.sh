#!/usr/bin/env bash
# Pi = simple « sortie maison » pour Messenger/Instagram : un relais SOCKS5 joignable UNIQUEMENT par le tunnel.
# Rien n'est stocké sur la carte. À lancer en root sur le Pi, après 2-tunnel.sh pi …
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -q && apt-get -y -q install microsocks wireguard-tools ufw
# Ménager la carte : journaux en mémoire seulement
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nStorage=volatile\nRuntimeMaxUse=50M\n' > /etc/systemd/journald.conf.d/memoire.conf
systemctl restart systemd-journald
# Relais : écoute seulement sur l'adresse du tunnel, n'accepte que le VPS (10.77.0.1)
cat > /etc/systemd/system/relais-maison.service <<'U'
[Unit]
Description=Sortie maison pour Messenger/Instagram (SOCKS5 sur le tunnel)
After=wg-quick@wg0.service
Requires=wg-quick@wg0.service
[Service]
ExecStart=/usr/bin/microsocks -i 10.77.0.2 -p 1080
Restart=always
RestartSec=5
DynamicUser=yes
[Install]
WantedBy=multi-user.target
U
systemctl daemon-reload && systemctl enable --now relais-maison
# Pare-feu : rien n'entre, sauf SSH depuis la maison et le tunnel
LAN=$(ip -4 route | awk '/proto kernel/ && /eth0|wlan0/ {print $1; exit}')
ufw --force reset >/dev/null; ufw default deny incoming; ufw default allow outgoing
[ -n "$LAN" ] && ufw allow from "$LAN" to any port 22 proto tcp
ufw allow in on wg0 from 10.77.0.1 to any port 1080 proto tcp
ufw --force enable
# Chien de garde matériel : redémarre si le Pi se fige
mkdir -p /etc/systemd/system.conf.d
printf '[Manager]\nRuntimeWatchdogSec=15\n' > /etc/systemd/system.conf.d/watchdog.conf
systemctl daemon-reexec
systemctl is-active relais-maison && echo "Relais prêt sur 10.77.0.2:1080"

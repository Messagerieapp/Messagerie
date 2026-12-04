#!/usr/bin/env bash
# Prépare un Raspberry Pi 4 (Raspberry Pi OS Lite 64 bits) pour le serveur Messagerie.
# À lancer en root sur le Pi. Rejouable sans danger. Aucun secret ici.
set -euo pipefail
[ "$(uname -m)" = aarch64 ] || { echo "Il faut le système 64 bits (aarch64)."; exit 1; }
export DEBIAN_FRONTEND=noninteractive

echo "== 1. Ménage et mises à jour"
apt-get update
apt-get -y purge 'triggerhappy' 'modemmanager' 2>/dev/null || true
apt-get -y full-upgrade
apt-get -y install ca-certificates curl rsync wireguard-tools zram-tools \
  unattended-upgrades watchdog jq ufw
apt-get -y autoremove --purge

echo "== 2. Docker (dépôt officiel)"
command -v docker >/dev/null || curl -fsSL https://get.docker.com | sh
mkdir -p /etc/docker
cat > /etc/docker/daemon.json <<'J'
{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true }
J
systemctl restart docker

echo "== 3. Ménagement du disque"
sed -i -E 's#^(PARTUUID=[^ ]+ +/ +ext4 +)defaults([^ ]*)#\1defaults,noatime\2#' /etc/fstab
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=100M\n' > /etc/systemd/journald.conf.d/taille.conf
printf 'ALGO=zstd\nPERCENT=25\nPRIORITY=100\n' > /etc/default/zramswap
systemctl disable --now dphys-swapfile 2>/dev/null || true
systemctl enable --now zramswap
sysctl -w vm.swappiness=10 >/dev/null; echo vm.swappiness=10 > /etc/sysctl.d/90-messagerie.conf

echo "== 4. Pi allégé + chien de garde"
CFG=/boot/firmware/config.txt; [ -f "$CFG" ] || CFG=/boot/config.txt
grep -q '^# messagerie' "$CFG" || cat >> "$CFG" <<'C'
# messagerie : serveur sans écran
gpu_mem=16
dtparam=watchdog=on
dtoverlay=disable-bt
C
if ip -4 addr show eth0 2>/dev/null | grep -q inet; then
  grep -q 'disable-wifi' "$CFG" || echo 'dtoverlay=disable-wifi' >> "$CFG"
fi
mkdir -p /etc/systemd/system.conf.d
printf '[Manager]\nRuntimeWatchdogSec=15\nRebootWatchdogSec=2min\n' > /etc/systemd/system.conf.d/watchdog.conf
systemctl disable --now bluetooth hciuart avahi-daemon 2>/dev/null || true

echo "== 5. Mises à jour de sécurité automatiques (la nuit)"
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades
mkdir -p /etc/systemd/system/apt-daily-upgrade.timer.d
printf '[Timer]\nOnCalendar=\nOnCalendar=*-*-* 04:30\nRandomizedDelaySec=20m\n' > /etc/systemd/system/apt-daily-upgrade.timer.d/heure.conf

echo "== 6. Pare-feu : rien n'entre sauf SSH depuis la maison et le tunnel"
LAN=$(ip -4 route | awk '/proto kernel/ && /eth0|wlan0/ {print $1; exit}')
ufw --force reset >/dev/null
ufw default deny incoming; ufw default allow outgoing
[ -n "$LAN" ] && ufw allow from "$LAN" to any port 22 proto tcp
ufw allow in on wg0
ufw --force enable

systemctl daemon-reload
echo "Pi prêt. Redémarrage conseillé (watchdog, Bluetooth/Wi-Fi coupés)."

# Docker attend le tunnel (l'aiguilleur n'écoute que sur 10.77.0.2)
mkdir -p /etc/systemd/system/docker.service.d
printf '[Unit]\nAfter=wg-quick@wg0.service\nWants=wg-quick@wg0.service\n' > /etc/systemd/system/docker.service.d/tunnel.conf
systemctl daemon-reload

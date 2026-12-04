#!/usr/bin/env bash
# Tunnel WireGuard : le Pi appelle le VPS (rien à ouvrir sur la box).
#   Sur le VPS : bash 2-tunnel.sh vps            → affiche la clé publique du VPS
#   Sur le Pi  : bash 2-tunnel.sh pi <IP_VPS> <CLE_PUB_VPS>  → affiche la clé publique du Pi
#   Sur le VPS : bash 2-tunnel.sh ajouter-pi <CLE_PUB_PI>
# Adresses : VPS 10.77.0.1, Pi 10.77.0.2, port UDP 51820 sur le VPS uniquement.
set -euo pipefail
role=${1:?vps|pi|ajouter-pi}
command -v wg >/dev/null || { apt-get update && apt-get -y install wireguard-tools; }
umask 077; mkdir -p /etc/wireguard; cd /etc/wireguard
[ -f prive.key ] || { wg genkey > prive.key; wg pubkey < prive.key > public.key; }
case "$role" in
vps)
  cat > wg0.conf <<C
[Interface]
Address = 10.77.0.1/24
ListenPort = 51820
PrivateKey = $(cat prive.key)
C
  systemctl enable --now wg-quick@wg0
  echo "CLE_PUB_VPS=$(cat public.key)";;
ajouter-pi)
  wg set wg0 peer "${2:?cle pi}" allowed-ips 10.77.0.2/32
  wg-quick save wg0; echo "Pi ajouté.";;
pi)
  cat > wg0.conf <<C
[Interface]
Address = 10.77.0.2/24
PrivateKey = $(cat prive.key)

[Peer]
PublicKey = ${3:?cle vps}
Endpoint = ${2:?ip vps}:51820
AllowedIPs = 10.77.0.1/32
PersistentKeepalive = 25
C
  systemctl enable --now wg-quick@wg0
  echo "CLE_PUB_PI=$(cat public.key)";;
esac

#!/usr/bin/env bash
# Mode Podcast - installation sur la Fire TV depuis un Mac ou un PC Linux
set -u
cd "$(dirname "$0")"
PKG=fr.modepodcast.tv
echo "Sur la Fire TV : Paramètres > Ma Fire TV > Options pour les développeurs > Débogage ADB : Activé"
if ! command -v adb >/dev/null; then
  os=$(uname | tr A-Z a-z); [ "$os" = darwin ] || os=linux
  [ -x platform-tools/adb ] || { echo "Téléchargement de l'outil ADB officiel de Google..."
    curl -fsSLo pt.zip "https://dl.google.com/android/repository/platform-tools-latest-$os.zip" && unzip -oq pt.zip && rm pt.zip; }
  ADB=./platform-tools/adb
else ADB=adb; fi
DEF=$(cat ip.txt 2>/dev/null | tr -d "\r\n")
read -rp "Adresse IP de la Fire TV [${DEF}] : " IP; IP=${IP:-$DEF}
echo "Si une fenêtre apparaît sur la télé, coche « Toujours autoriser » puis OK."
$ADB connect "$IP:5555"; sleep 8; $ADB connect "$IP:5555" | grep -q connected || { echo "Pas de connexion."; exit 1; }
D="-s $IP:5555"
[ -f ModePodcast.apk ] && $ADB $D install -r ModePodcast.apk
$ADB $D shell pm grant $PKG android.permission.WRITE_SECURE_SETTINGS
$ADB $D shell am start -n $PKG/.MainActivity >/dev/null; sleep 3
if ! $ADB $D shell settings get secure enabled_accessibility_services | grep -q $PKG; then
  $ADB $D shell settings put secure enabled_accessibility_services $PKG/$PKG.PodcastService
  $ADB $D shell settings put secure accessibility_enabled 1
fi
$ADB $D shell settings get secure enabled_accessibility_services | grep -q $PKG \
  && echo "C'est prêt ! Garde la touche Menu enfoncée 1 seconde pendant une vidéo." \
  || echo "L'activation n'a pas marché."
$ADB disconnect >/dev/null 2>&1

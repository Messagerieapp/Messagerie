#!/usr/bin/env bash
# Envoie un message à l'utilisateur dans son appli Messagerie (compte « Messagerie »).
# À utiliser par n'importe quel fil Claude ou la tâche de nuit, par ex. quand son accord est nécessaire :
#   tool/prevenir.sh "🔐 Ton accord est nécessaire : mettre à jour le serveur" "https://claude.ai/code/project/…?thread=…"
# Fonctionnement : écrit .controle/message.md sur la branche claude/… courante et la pousse ;
# le workflow rapport.yml l'envoie au serveur (signé GitHub, aucun secret). Aucune donnée personnelle dans le texte.
set -euo pipefail
text=${1:?texte du message}
link=${2:-}
branch=$(git rev-parse --abbrev-ref HEAD)
case "$branch" in claude/*) ;; *) echo "À lancer depuis une branche claude/… (pas $branch)" >&2; exit 1;; esac
mkdir -p .controle
{
  echo "$text"
  [ -n "$link" ] && { echo; echo "Répondre ici : $link"; }
  echo
  echo "<!-- $(date -u +%FT%TZ) -->"
} > .controle/message.md
git add .controle/message.md
git commit -qm "Message pour l'utilisateur" -- .controle/message.md
for i in 1 2 3 4; do git push -q -u origin "$branch" && exit 0; sleep $((2**i)); done
echo "Envoi impossible (push refusé)" >&2; exit 1

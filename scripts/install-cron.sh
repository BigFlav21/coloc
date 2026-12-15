#!/usr/bin/env bash
# Installe (ou met à jour) la tâche cron de l'utilisateur courant qui lance
# scripts/deploy.sh chaque minute (il vérifie lui-même toutes les 30 s). Ne demande pas sudo.
# Désinstaller : ./scripts/install-cron.sh --remove
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd)"
marker="# coloc-deploy"
line="* * * * * bash $root/scripts/deploy.sh >> $root/logs/deploy.log 2>&1 $marker"

current="$(crontab -l 2>/dev/null | grep -vF "$marker" || true)"
if [ "${1:-}" = --remove ]; then
  printf '%s\n' "$current" | sed '/^$/d' | crontab -
  echo "Tâche cron coloc-deploy supprimée."
  exit 0
fi

mkdir -p logs
printf '%s\n%s\n' "$current" "$line" | sed '/^$/d' | crontab -
echo "Tâche cron installée :"
echo "  $line"
echo "Suivre les déploiements : tail -f $root/logs/deploy.log"

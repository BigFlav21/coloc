#!/usr/bin/env bash
# Déploiement continu, lancé par cron (voir scripts/install-cron.sh).
# Récupère l'image publiée par la CI (uniquement après lint + tests + test de fumée
# verts sur main), sauvegarde la base, relance le conteneur et vérifie sa santé.
# Si la nouvelle version n'est pas saine : retour à la version précédente, et cette
# image n'est plus retentée.
# Silencieux quand il n'y a rien à faire. Option --force : redéploie même sans changement.
#
# Tout le corps est dans main() : bash le lit en entier avant de l'exécuter, donc le
# git merge ci-dessous peut modifier ce fichier sans casser l'exécution en cours.

export PATH="/usr/local/bin:/usr/bin:/bin:${PATH:-}"
source "$(dirname "$0")/_common.sh"

IMAGE="${COLOC_IMAGE:-ghcr.io/bigflav21/coloc:main}"
KEEP_BACKUPS="${COLOC_KEEP_BACKUPS:-14}"
HEALTH_TIMEOUT="${COLOC_HEALTH_TIMEOUT:-120}"
FAILED_FILE=data/.deploy-failed

log() { echo "$(date '+%F %T') $*"; }

wait_healthy() {
  local waited=0 status
  while [ "$waited" -lt "$HEALTH_TIMEOUT" ]; do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' coloc-app 2>/dev/null || true)"
    [ "$status" = healthy ] && return 0
    [ "$status" = unhealthy ] && return 1
    sleep 5
    waited=$((waited + 5))
  done
  return 1
}

backup_db() {
  [ -f data/coloc.db ] || return 0
  local name="coloc-$(date +%Y%m%d-%H%M%S).db"
  mkdir -p data/backups
  # Sauvegarde cohérente via l'API SQLite si l'app tourne, sinon simple copie.
  if docker exec coloc-app python -c "import sqlite3,sys
s = sqlite3.connect('/data/coloc.db'); d = sqlite3.connect(sys.argv[1])
s.backup(d); d.close(); s.close()" "/data/backups/$name" 2>/dev/null; then
    :
  else
    cp data/coloc.db "data/backups/$name"
  fi
  log "base sauvegardée : data/backups/$name"
  ls -1t data/backups/coloc-*.db | tail -n "+$((KEEP_BACKUPS + 1))" | xargs -r rm --
}

main() {
  # Un seul déploiement à la fois (cron toutes les 5 minutes).
  exec 9>data/.deploy.lock
  flock -n 9 || exit 0

  if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
    log "ERREUR : impossible de récupérer $IMAGE (réseau, ou paquet GHCR privé ?)"
    exit 1
  fi
  local new_id running
  new_id="$(docker image inspect -f '{{.Id}}' "$IMAGE")"
  running="$(docker inspect -f '{{.Image}}' coloc-app 2>/dev/null || true)"

  if [ "${1:-}" != --force ]; then
    [ "$new_id" = "$running" ] && exit 0
    [ -f "$FAILED_FILE" ] && [ "$(cat "$FAILED_FILE")" = "$new_id" ] && exit 0
  fi

  local revision prev_head
  revision="$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$IMAGE")"
  log "déploiement de ${revision:-?} ($new_id)"

  # 1. Aligner compose et scripts sur le commit de l'image.
  prev_head="$(git rev-parse HEAD)"
  if [ -n "$revision" ]; then
    git fetch -q origin
    if ! git merge -q --ff-only "$revision"; then
      log "ERREUR : git ne peut pas avancer jusqu'à $revision (modifications locales ou branche divergente ?). Abandon."
      exit 1
    fi
  fi

  # 2. Sauvegarde de la base.
  backup_db

  # 3. Bascule : coloc:local est l'image utilisée par docker-compose.yml.
  docker image inspect coloc:local >/dev/null 2>&1 && docker tag coloc:local coloc:previous
  docker tag "$IMAGE" coloc:local
  dc up -d --no-build --remove-orphans

  # 4. Vérification, ou retour arrière.
  if wait_healthy; then
    rm -f "$FAILED_FILE"
    log "OK : ${revision:-?} en production"
    docker image prune -f >/dev/null
    return 0
  fi

  log "ERREUR : la nouvelle version n'est pas saine, retour arrière. Derniers logs :"
  docker logs --tail 40 coloc-app 2>&1 | sed 's/^/    /'
  echo "$new_id" >"$FAILED_FILE"
  git reset -q --keep "$prev_head" || log "git : impossible de revenir à $prev_head"
  if docker image inspect coloc:previous >/dev/null 2>&1; then
    docker tag coloc:previous coloc:local
    dc up -d --no-build --remove-orphans
    wait_healthy && log "retour arrière OK" || log "ERREUR : la version précédente n'est pas saine non plus"
  fi
  exit 1
}

main "$@"
exit

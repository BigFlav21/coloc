#!/usr/bin/env bash
# Déploiement continu, lancé par cron chaque minute (voir scripts/install-cron.sh).
# Chaque passage vérifie l'image plusieurs fois dans la minute (toutes les
# COLOC_POLL_INTERVAL secondes, 30 par défaut), car cron ne descend pas sous la minute.
# Récupère l'image publiée par la CI (uniquement après lint + tests + test de fumée
# verts sur main), sauvegarde la base, relance le conteneur et vérifie sa santé.
# Si la nouvelle version n'est pas saine : retour à la version précédente, et cette
# image n'est plus retentée.
# Silencieux quand il n'y a rien à faire.
# Option --force : une seule vérification, qui redéploie même sans changement
# (y compris une image marquée en échec).
#
# Tout le corps est dans des fonctions appelées par main() : bash les lit en entier
# avant de les exécuter, donc le git merge ci-dessous peut modifier ce fichier sans
# casser l'exécution en cours.

export PATH="/usr/local/bin:/usr/bin:/bin:${PATH:-}"
source "$(dirname "$0")/_common.sh"

IMAGE="${COLOC_IMAGE:-ghcr.io/bigflav21/coloc:main}"
POLL_INTERVAL="${COLOC_POLL_INTERVAL:-30}"
KEEP_BACKUPS="${COLOC_KEEP_BACKUPS:-14}"
HEALTH_TIMEOUT="${COLOC_HEALTH_TIMEOUT:-120}"
FAILED_FILE=data/.deploy-failed
PULL_ERROR_FILE=data/.deploy-pull-error

log() { echo "$(date '+%F %T') $*"; }

wait_healthy() {
  local start=$SECONDS status
  while [ $((SECONDS - start)) -lt "$HEALTH_TIMEOUT" ]; do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' coloc-app 2>/dev/null || true)"
    [ "$status" = healthy ] && return 0
    [ "$status" = unhealthy ] && return 1
    sleep 1
  done
  return 1
}

backup_db() {
  [ -f data/coloc.db ] || return 0
  local name
  name="coloc-$(date +%Y%m%d-%H%M%S).db"
  mkdir -p data/backups
  # Sauvegarde cohérente via l'API SQLite si l'app tourne, sinon simple copie.
  if ! docker exec coloc-app python -c "import sqlite3,sys
s = sqlite3.connect('/data/coloc.db'); d = sqlite3.connect(sys.argv[1])
s.backup(d); d.close(); s.close()" "/data/backups/$name" 2>/dev/null; then
    cp data/coloc.db "data/backups/$name" || return 1
  fi
  log "base sauvegardée : data/backups/$name"
  ls -1t data/backups/coloc-*.db | tail -n "+$((KEEP_BACKUPS + 1))" | xargs -r rm --
}

# Une vérification. Retourne 0 si rien à faire ou déploiement réussi, 1 sinon.
# Appelée dans un « || » : set -e n'y agit pas, chaque étape gère donc son erreur.
deploy_once() {
  local force="$1" new_id running revision prev_head

  # Une erreur de pull (réseau, GHCR) n'est journalisée qu'une fois jusqu'au retour à la normale.
  if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
    if [ ! -f "$PULL_ERROR_FILE" ]; then
      log "ERREUR : impossible de récupérer $IMAGE (réseau, ou paquet GHCR privé ?). Prochain message au rétablissement."
      touch "$PULL_ERROR_FILE"
    fi
    return 1
  fi
  if [ -f "$PULL_ERROR_FILE" ]; then
    rm -f "$PULL_ERROR_FILE"
    log "registre de nouveau joignable"
  fi

  new_id="$(docker image inspect -f '{{.Id}}' "$IMAGE")"
  running="$(docker inspect -f '{{.Image}}' coloc-app 2>/dev/null || true)"
  if [ "$force" != yes ]; then
    [ "$new_id" = "$running" ] && return 0
    [ -f "$FAILED_FILE" ] && [ "$(cat "$FAILED_FILE")" = "$new_id" ] && return 0
  fi

  revision="$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$IMAGE")"
  log "déploiement de ${revision:-?} ($new_id)"

  # 1. Aligner compose et scripts sur le commit de l'image.
  prev_head="$(git rev-parse HEAD)"
  if [ -n "$revision" ]; then
    if ! git fetch -q origin; then
      log "ERREUR : git fetch impossible, nouvel essai au prochain passage"
      return 1
    fi
    if ! git merge -q --ff-only "$revision"; then
      log "ERREUR : git ne peut pas avancer jusqu'à $revision (modifications locales ou branche divergente ?)."
      log "Image ignorée : corriger le dépôt puis lancer ./scripts/deploy.sh --force"
      echo "$new_id" >"$FAILED_FILE"
      return 1
    fi
  fi

  # 2. Sauvegarde de la base.
  if ! backup_db; then
    log "ERREUR : sauvegarde de la base impossible, déploiement annulé"
    git reset -q --keep "$prev_head" || true
    return 1
  fi

  # 3. Bascule : coloc:local est l'image utilisée par docker-compose.yml.
  if docker image inspect coloc:local >/dev/null 2>&1; then
    docker tag coloc:local coloc:previous
  fi
  if ! docker tag "$IMAGE" coloc:local; then
    log "ERREUR : docker tag impossible, déploiement annulé"
    git reset -q --keep "$prev_head" || true
    return 1
  fi
  # Si compose échoue, le conteneur ne sera pas healthy et le retour arrière s'applique.
  dc up -d --no-build --remove-orphans || log "ERREUR : docker compose up a échoué"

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
    if wait_healthy; then
      log "retour arrière OK"
    else
      log "ERREUR : la version précédente n'est pas saine non plus"
    fi
  fi
  return 1
}

main() {
  # Un seul déploiement à la fois : si un passage dure plus d'une minute
  # (déploiement en cours), le suivant s'arrête tout de suite.
  if ! command -v flock >/dev/null; then
    log "ERREUR : flock introuvable (paquet util-linux)"
    exit 1
  fi
  exec 9>data/.deploy.lock
  flock -n 9 || exit 0

  if [ "${1:-}" = --force ]; then
    deploy_once yes
    exit
  fi

  # Vérifications à 0 s, 30 s, ... sans dépasser la minute, jusqu'au prochain cron.
  local checks=$((60 / POLL_INTERVAL)) i
  [ "$checks" -ge 1 ] || checks=1
  for ((i = 1; i <= checks; i++)); do
    deploy_once no || exit 1
    [ "$i" -lt "$checks" ] && sleep "$POLL_INTERVAL"
  done
  exit 0
}

main "$@"
exit

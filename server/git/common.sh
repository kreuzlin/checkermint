# shellcheck shell=bash disable=SC2034
# What the scripts in /usr/local/lib/checkermint-git share. They run as
# checkermint-run, as which nobody can log in; the files belong to root.
[ "$(id -un)" = checkermint-run ] || { echo "run this as checkermint-run" >&2; exit 1; }
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8
export HOME=/var/lib/checkermint-git
unset DOCKER_HOST DOCKER_CONTEXT COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES
LIB=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STATE=$HOME
RESTORE_LOCK=$STATE/restore-test.lock
VOLUME=checkermint-git_forgejo_data
umask 077
cd "$STATE" || exit 1

compose() { docker compose --env-file /etc/checkermint-git/env -f "$LIB/compose.yaml" "$@"; }
# The image compose.yaml names, and the one that runs.
wanted_image() { sed -n 's/^ *image: *//p' "$LIB/compose.yaml" | head -n 1; }
running_image() {
  docker inspect -f '{{.Config.Image}}' checkermint-git-forgejo-1 2>/dev/null || true
}
# A throwaway container gets as few rights as Forgejo itself.
SMALL=(--rm --network none --cap-drop ALL --security-opt no-new-privileges)
# start: start Forgejo with compose.yaml, wait up to 5 minutes until it is healthy.
start() {
  local status=""
  compose up -d forgejo || return 1
  for _ in $(seq 60); do
    status=$(docker inspect -f '{{.State.Health.Status}}' checkermint-git-forgejo-1 2>/dev/null || true)
    if [ "$status" = healthy ]; then
      echo "Forgejo is healthy: $(running_image)"
      return 0
    fi
    sleep 5
  done
  echo "Forgejo is not healthy (status: ${status:-none}); the end of its log:" >&2
  compose logs --no-color --tail 40 forgejo >&2
  return 1
}

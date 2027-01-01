# shellcheck shell=bash disable=SC2034
# What the scripts in /usr/local/lib/<name> share. They run as the service account,
# as which nobody can log in; the files belong to root. What differs between the
# web servers is in site.sh, next to them.
LIB=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# What site.sh may change.
media_backup=no
restore_skip=""
# shellcheck disable=SC2329 # deploy.sh calls it
check_more() { :; }
# shellcheck source=SCRIPTDIR/../site.sh
. "$LIB/site.sh"
[ "$(id -un)" = "$service" ] || { echo "run this as $service" >&2; exit 1; }
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8
export HOME=/var/lib/$name
unset DOCKER_HOST DOCKER_CONTEXT COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES
STATE=$HOME
BACKUPS=$STATE/backups
PIN=$STATE/pin              # the build that stays after a rollback; missing: latest
LIVE=$STATE/live            # the commits that were live, newest last
DEPLOY_LOCK=$STATE/deploy.lock
RESTORE_LOCK=$STATE/restore-test.lock
umask 077
cd "$STATE" || exit 1

pinned() { cat "$PIN" 2>/dev/null || true; }
compose() {
  local tag
  tag=$(pinned)
  IMAGE_TAG=${tag:-latest} docker compose --env-file "/etc/$name/env" -f "$LIB/compose.yaml" "$@"
}

#!/bin/sh
# Deploy the latest images on the production server (run from the repo
# checkout, e.g. /srv/checkermint); see docs/deployment.md, section 4.
#
#   1. Remember the image of every running container
#      (local tag checkermint-previous:<service>, list in .deploy-previous).
#   2. git pull, pull the images, migrate, start the new containers.
#   3. Check the site through Caddy on this server: /version must report the
#      commit of the web image, the home page must answer.
#   4. If step 2 or 3 fails: start the remembered images again (rollback),
#      check the site again and record the failed images in .deploy-failed.
#
#   scripts/deploy.sh             deploy as above
#   scripts/deploy.sh --rollback  go back to the images that ran before the
#                                 last deploy (.deploy-previous), then check
#
# Environment: IMAGE_TAG=sha-<commit> pins a build (rollback by hand);
# DEPLOY_NO_PULL=1 skips pulling images (deliberate rollback test).
# Exit code: 0 deployed (or rolled back on request) and the site checked;
# 1 failed: rolled back, or nothing changed (see the output).
set -eu
# The whole script is one block, so sh has read all of it before
# `git pull` can replace the file.
{
cd "$(dirname "$0")/.."

compose() { docker compose -f compose.prod.yaml "$@"; }
log() { echo "deploy: $*"; }

NAME=checkermint
PREVIOUS=.deploy-previous
FAILED=.deploy-failed
CHECK_TRIES=12   # x 5 s
CHECK_DELAY=5

# One deploy at a time: wait for a running one.
if [ -z "${DEPLOY_LOCKED:-}" ]; then
  exec 9>"/tmp/$NAME-deploy.lock"
  flock 9
fi

# "<service> <image reference>" for every service, as compose resolves it now
# (IMAGE_TAG included).
configured_images() {
  compose config --format json | python3 -c '
import json, sys
for name, service in json.load(sys.stdin)["services"].items():
    if "image" in service:
        print(name, service["image"])
'
}

site_address() {
  compose config --format json | python3 -c '
import json, sys
print(json.load(sys.stdin)["services"]["caddy"]["environment"]["SITE_ADDRESS"])
'
}

image_id() { docker image inspect -f '{{.Id}}' "$1" 2>/dev/null || echo none; }
container_image() {
  c=$(compose ps -q "$1" 2>/dev/null || true)
  if [ -n "$c" ]; then docker inspect -f '{{.Image}}' "$c"; else echo none; fi
}

# Commit baked into the web image (APP_COMMIT, set by CI).
expected_commit() {
  web_ref=$(configured_images | awk '$1 == "web" { print $2 }')
  docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$web_ref" |
    sed -n 's/^APP_COMMIT=//p'
}

# The site answers through Caddy, /version shows the expected commit and the
# home page returns 2xx/3xx. Retries for up to CHECK_TRIES x CHECK_DELAY s.
check_site() {
  expected=$(expected_commit)
  site=$(site_address)
  case $site in
    :*) base="http://127.0.0.1$site"; set -- ;;
    *) base="https://$site"; set -- --resolve "$site:443:127.0.0.1" ;;
  esac
  i=0
  while [ "$i" -lt "$CHECK_TRIES" ]; do
    if version=$(curl -fsS --max-time 5 "$@" "$base/version" 2>/dev/null) &&
      echo "$version" | grep -q "\"commit\": \"$expected\"" &&
      curl -fsS -o /dev/null --max-time 10 "$@" "$base/" 2>/dev/null; then
      log "site OK, commit $expected"
      return 0
    fi
    i=$((i + 1))
    sleep "$CHECK_DELAY"
  done
  log "site check FAILED (expected commit $expected, got: ${version:-no answer})"
  return 1
}

# Start the remembered images again for every service whose image changed,
# then check the site. $1: what failed. Exits 1 (after a requested rollback:
# 0 if the site is fine again).
rollback() {
  what=$1
  log "$what - rolling back"
  : >"$FAILED.new"
  services=""
  configured_images >"$PREVIOUS.refs"
  while read -r service old_id; do
    ref=$(awk -v s="$service" '$1 == s { print $2 }' "$PREVIOUS.refs")
    [ -n "$ref" ] || continue
    new_id=$(image_id "$ref")
    [ "$new_id" = "$old_id" ] || echo "$ref $new_id" >>"$FAILED.new"
    if [ "$new_id" != "$old_id" ] || [ "$(container_image "$service")" != "$old_id" ]; then
      docker tag "$NAME-previous:$service" "$ref"
      services="$services $service"
    fi
  done <"$PREVIOUS"
  rm -f "$PREVIOUS.refs"
  mv "$FAILED.new" "$FAILED"

  status=0
  if [ -n "$services" ]; then
    log "restarting previous images:$services"
    # shellcheck disable=SC2086
    compose up -d --no-deps --force-recreate $services || status=1
  else
    log "the previous images are running already"
  fi
  if [ "$status" = 0 ] && check_site; then
    log "ROLLED BACK: the previous version runs again, the site answers." \
      "Migrations are not rolled back."
    [ "${REQUESTED:-}" = 1 ] && exit 0
  else
    log "ROLLBACK FAILED: the site does not answer correctly. Check at once:" \
      "docker compose -f compose.prod.yaml ps; ... logs --tail 100 web caddy"
  fi
  exit 1
}

# Requested rollback: back to what ran before the last deploy.
if [ "${1:-}" = --rollback ]; then
  if [ ! -s "$PREVIOUS" ]; then
    log "no $PREVIOUS: nothing to roll back to"
    exit 1
  fi
  REQUESTED=1
  rollback "rollback requested"
fi
if [ $# -gt 0 ]; then
  echo "usage: scripts/deploy.sh [--rollback]" >&2
  exit 2
fi

# 1. Remember what runs now.
: >"$PREVIOUS"
for service in $(compose ps --services --status running); do
  id=$(container_image "$service")
  [ "$id" != none ] || continue
  docker tag "$id" "$NAME-previous:$service"
  echo "$service $id" >>"$PREVIOUS"
done

# 2. Update. Failing before anything was restarted: nothing to roll back.
if ! git pull --ff-only; then
  log "git pull failed, nothing changed"
  exit 1
fi
if [ -z "${DEPLOY_NO_PULL:-}" ]; then
  # The app, Caddy (patch releases of its pinned minor tag) and GearsBot.
  # PostgreSQL is pulled by hand (docs/deployment.md).
  if ! compose pull web caddy sim; then
    log "pull failed, nothing changed"
    exit 1
  fi
fi
compose up -d db || rollback "database did not start"
# Migrations run once, before the new version takes traffic.
compose run --rm web python manage.py migrate --noinput ||
  rollback "migration failed"
compose up -d --remove-orphans || rollback "containers did not start"

# 3. Check the site.
check_site || rollback "the site does not answer correctly after the update"

rm -f "$FAILED"
docker image prune -f
compose ps
exit
}

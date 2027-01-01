#!/bin/bash
# Start the newest images on the production server; docs/deployment.md, section 4.
#
#   1. Remember the image of every running container
#      (local tag <name>-previous:<service>, list in deploy-previous).
#   2. Pull all images, migrate, start the containers that changed.
#   3. Check the site through Caddy on this server: /version must report the
#      commit of the web image, the home page must answer.
#   4. If step 2 or 3 fails: start the remembered images again (rollback),
#      record the failed images in deploy-failed (auto-update.sh does not retry
#      them) and mail DEPLOY_ALERT_RECIPIENTS.
#
# It never fetches code: compose.yaml, the Caddyfile and these scripts come with
# a deploy of the machine (docs/deployment.md), and the version from the file pin.
#
# Environment: DEPLOY_NO_PULL=1 skips pulling images; RECREATE="caddy ..." starts
# these containers anew even if nothing else changed (a new Caddyfile).
set -eu
# The whole script is one block, so bash has read all of it before a deploy of
# the machine can replace the file.
{
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
# Whoever started it may go away: a deploy is always finished.
trap '' HUP PIPE

log() { echo "deploy: $*"; }

PREVIOUS=deploy-previous
FAILED=deploy-failed
ALERTED=deploy-alert
CHECK_TRIES=12   # x 5 s
CHECK_DELAY=5

# One deploy at a time: wait for a running one (whoever holds the
# lock already sets DEPLOY_LOCKED).
if [ -z "${DEPLOY_LOCKED:-}" ]; then
  exec 9>"$DEPLOY_LOCK"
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

# address_of <setting>: an address Caddy serves, as in the settings.
address_of() {
  compose config --format json | python3 -c '
import json, sys
print(json.load(sys.stdin)["services"]["caddy"]["environment"].get(sys.argv[1]) or "")
' "$1"
}

# fetch <address> <path> [curl option...]: ask Caddy on this server.
fetch() {
  local address=$1 path=$2
  shift 2
  case $address in
    :*) curl -fsS --max-time 10 "$@" "http://127.0.0.1$address$path" ;;
    http://*) curl -fsS --max-time 10 "$@" --resolve "${address#http://}:80:127.0.0.1" "$address$path" ;;
    *) curl -fsS --max-time 10 "$@" --resolve "$address:443:127.0.0.1" "https://$address$path" ;;
  esac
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

live_version() { fetch "$(address_of SITE_ADDRESS)" /version; }

# The site answers through Caddy, /version shows the expected commit and the
# home page returns 2xx/3xx, and so does what check_more in site.sh asks for.
# Retries for up to CHECK_TRIES x CHECK_DELAY s.
check_site() {
  expected=$(expected_commit)
  site=$(address_of SITE_ADDRESS)
  i=0
  while [ "$i" -lt "$CHECK_TRIES" ]; do
    if version=$(fetch "$site" /version 2>/dev/null) &&
      echo "$version" | grep -q "\"commit\": \"$expected\"" &&
      fetch "$site" / -o /dev/null 2>/dev/null && check_more; then
      log "site OK, commit $expected"
      return 0
    fi
    i=$((i + 1))
    sleep "$CHECK_DELAY"
  done
  log "site check FAILED (expected commit $expected, got: ${version:-no answer})"
  return 1
}

# Mail DEPLOY_ALERT_RECIPIENTS once per distinct event (repeated failures of
# the same kind, e.g. every minute from cron, send no further mail until a
# deploy succeeds). $1: subject; body on stdin.
notify() {
  body=$(cat)
  key=$(printf '%s\n%s' "$1" "$(cat "$FAILED" 2>/dev/null || true)" | sha256sum | cut -c1-16)
  if [ "$(cat "$ALERTED" 2>/dev/null || true)" = "$key" ]; then
    log "mail already sent for this failure: $1"
    return 0
  fi
  text=$(printf '%s\n\nServer: %s\nZeit: %s\nLog: journalctl -t %s-update (automatisch) oder Ausgabe des Befehls\nAnleitung: docs/deployment.md, Abschnitt 4\n' \
    "$body" "$(hostname)" "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$name")
  # The running web container sends it (after a rollback: the old version);
  # fall back to a one-off container of the configured image.
  if printf '%s\n' "$text" | compose exec -T web python manage.py notify_deploy "$1" ||
    printf '%s\n' "$text" | compose run --rm --no-deps -T web python manage.py notify_deploy "$1"; then
    echo "$key" >"$ALERTED"
    log "mail sent: $1"
  else
    log "could not send mail: $1"
  fi
}

# Start the remembered images again for every service whose image changed,
# then check the site. $1: what failed.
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
      docker tag "$name-previous:$service" "$ref"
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
  fi
  if [ "$status" = 0 ] && check_site; then
    notify "Deploy fehlgeschlagen, alte Version wiederhergestellt" <<EOF
Der automatische Deploy ist fehlgeschlagen: $what.

Die vorherige Version läuft wieder (Rollback), die Website ist erreichbar.
Zurückgesetzt:$services
Live: $(live_version 2>/dev/null || echo "?")

Nicht übernommene Images (werden nicht nochmals versucht, erst ein neues
Image aus der CI wird wieder deployt):
$(cat "$FAILED")

Hinweis: Migrationen werden beim Rollback nicht zurückgenommen.
EOF
  else
    notify "DRINGEND: Deploy fehlgeschlagen, Rollback hat nicht geklappt" <<EOF
Der automatische Deploy ist fehlgeschlagen: $what.

Auch der Rollback auf die vorherige Version hat die Website NICHT wieder
erreichbar gemacht. Bitte sofort auf dem Server prüfen:
  $name status
  $name logs web

Betroffene Images:
$(cat "$FAILED")
EOF
  fi
  exit 1
}

# 1. Remember what runs now.
: >"$PREVIOUS"
for service in $(compose ps --services --status running); do
  id=$(container_image "$service")
  [ "$id" != none ] || continue
  docker tag "$id" "$name-previous:$service"
  echo "$service $id" >>"$PREVIOUS"
done

# 2. Update. A failed pull changes nothing; it is mailed with its cause (once
# per failure until a deploy succeeds, see notify); network outages count too.
if [ -z "${DEPLOY_NO_PULL:-}" ]; then
  # All images: web (app), caddy (patch releases of the pinned minor tag) and
  # db (PostgreSQL 18.x minor updates; a major upgrade needs dump/restore).
  if ! pull_out=$(compose pull 2>&1); then
    printf '%s\n' "$pull_out"
    log "pull failed, nothing changed"
    notify "Deploy fehlgeschlagen: Image-Pull" <<EOF
Die Images konnten nicht heruntergeladen werden (docker compose pull).
Es wurde nichts verändert, die bisherige Version läuft weiter. Der nächste
automatische Lauf versucht es erneut.

Fehlermeldung (letzte Zeilen):
$(printf '%s\n' "$pull_out" | tail -n 20)
EOF
    exit 1
  fi
  printf '%s\n' "$pull_out"
fi
compose up -d db || rollback "Start der Datenbank fehlgeschlagen"
# Migrations run once, before the new version takes traffic.
compose run --rm web python manage.py migrate --noinput ||
  rollback "Migration fehlgeschlagen"
compose up -d --remove-orphans || rollback "Start der Container fehlgeschlagen"
if [ -n "${RECREATE:-}" ]; then
  # shellcheck disable=SC2086
  compose up -d --no-deps --force-recreate $RECREATE || rollback "Start der Container fehlgeschlagen"
fi

# 3. Check the site.
check_site || rollback "Website antwortet nach dem Update nicht korrekt"

rm -f "$FAILED" "$ALERTED"
commit=$(expected_commit)
if [ "$(tail -n 1 "$LIVE" 2>/dev/null || true)" != "$commit" ]; then
  { tail -n 19 "$LIVE" 2>/dev/null || true; echo "$commit"; } >"$LIVE.new"
  mv "$LIVE.new" "$LIVE"
fi
docker image prune -f
compose ps
exit
}

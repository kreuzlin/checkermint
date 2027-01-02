#!/bin/bash
# Start Forgejo with the real server/git/compose.yaml on empty volumes, behind the real
# Caddyfile, and wait for its healthcheck. Then ask for the sign-in page like a browser
# set to English: it must be German. CI runs this on every pull request, because a new
# version can refuse to start with our settings (#187). Made-up secrets, no ports, and
# everything is removed at the end.
# usage: tools/forgejo/check.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
project=forgejo-check network=forgejo-proxy made=""
export FORGEJO_SECRET_KEY=check-only FORGEJO_INTERNAL_TOKEN=check-only
compose() { docker compose -p "$project" -f server/git/compose.yaml "$@"; }
clean() {
    docker rm -f -v "$project-caddy" >/dev/null 2>&1 || true
    compose down -v --timeout 5 >/dev/null 2>&1 || true
    [ -z "$made" ] || docker network rm "$network" >/dev/null || true
}
trap clean EXIT
failed() { echo "$1; the end of the log of Forgejo:" >&2; compose logs --no-color --tail 40 forgejo >&2; exit 1; }
# again <command>: a registry that does not answer once must not stop a pull request.
again() { for wait in 5 15 30; do "$@" && return 0; echo "once more in $wait s: $*" >&2; sleep "$wait"; done; "$@"; }

clean
if ! docker network inspect "$network" >/dev/null 2>&1; then
    docker network create --subnet 172.30.0.0/24 "$network" >/dev/null     # as server/more.sh
    made=yes
fi
again compose pull --quiet forgejo
compose up -d forgejo
id=$(compose ps -aq forgejo)
health="" restarts=0
for _ in $(seq 90); do
    read -r health restarts < <(docker inspect -f '{{.State.Health.Status}} {{.RestartCount}}' "$id")
    [ "$health" != healthy ] || break
    [ "$restarts" -lt 2 ] || failed "Forgejo stops again and again"
    sleep 2
done
[ "$health" = healthy ] || failed "Forgejo does not get healthy (status: $health)"
echo "Forgejo is healthy: $(docker inspect -f '{{.Config.Image}}' "$id")"

image=$(sed -n '/^  caddy:/,/^  [a-z]/s/^ *image: *//p' server/app/compose.yaml)
again docker pull -q "$image" >/dev/null
caddy_test=()
# shellcheck source=server/site.sh
. server/site.sh
# http:// everywhere, so that Caddy asks nobody for a certificate.
addresses=("${caddy_test[@]/_ADDRESS=/_ADDRESS=http://}")
addresses=("${addresses[@]/_ADDRESSES=/_ADDRESSES=http://}")
docker run -d --name "$project-caddy" --network "$network" "${addresses[@]/#/--env=}" \
    -v "$PWD/server/app/Caddyfile:/etc/caddy/Caddyfile:ro" "$image" >/dev/null
for language in en-US,en de-CH,de fr; do
    page=$(docker exec "$id" curl -fsS --retry 10 --retry-all-errors --retry-delay 1 -H "Host: git.example.test" \
        -H "Accept-Language: $language" "http://$project-caddy/user/login") || failed "no sign-in page through Caddy"
    grep -q '<html lang="de-DE"' <<<"$page" || failed "the page is not German for a browser with $language"
    echo "German for a browser with $language"
done

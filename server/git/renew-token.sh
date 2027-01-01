#!/bin/bash
# A new INTERNAL_TOKEN for Forgejo, made on the server; part of renew-secrets.sh of
# Checkermint. Run by root. SECRET_KEY stays: it encrypts what is stored (two-factor
# keys, for example), and with another one that could not be read any more.
set -euo pipefail
umask 077
[ "$(id -u)" -eq 0 ] || { echo "run this with sudo" >&2; exit 1; }
LIB=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
env=/etc/checkermint-git/env
before=$env.before
image=$(sed -n 's/^ *image: *//p' "$LIB/compose.yaml" | head -n 1)
token=$(docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges \
    --entrypoint forgejo "$image" generate secret INTERNAL_TOKEN)
[[ "$token" =~ ^[A-Za-z0-9._-]{40,}$ ]] || { echo "Forgejo made no token, nothing changed" >&2; exit 1; }
start() { (cd / && runuser -u checkermint-run -- "$LIB/install.sh") > /dev/null 2>&1; }
new=$(mktemp /run/renew-token.XXXXXX)
trap 'rm -f "$new"' EXIT
{ grep -v '^FORGEJO_INTERNAL_TOKEN=' "$env"; echo "FORGEJO_INTERNAL_TOKEN=$token"; } > "$new"
cp -p "$env" "$before"
install -m 640 -o root -g checkermint-run "$new" "$env"
if start; then
    rm -f "$before"
    echo "Done: Forgejo runs with a new internal token."
else
    mv "$before" "$env"
    start || { echo "Forgejo does not run: checkermint-git status, checkermint-git logs" >&2; exit 1; }
    echo "Forgejo did not start with the new token; the old one is back." >&2
    exit 1
fi

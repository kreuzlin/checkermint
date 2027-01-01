#!/bin/bash
# Copy server/ into the throwaway server, into a new folder each time, and run
# setup.sh there. Meanwhile ask for /version four times a second and say how long
# it did not answer.
# usage: tools/rehearsal/setup.sh [folder]   default: server/ of this repository
#        tools/rehearsal/setup.sh --linard   as if linard had logged in and used sudo,
#                                            which access.sh wants to see first
set -euo pipefail
cd "$(dirname "$0")/../.."
name=""
# shellcheck source=/dev/null
. server/site.sh
server=$name-rehearsal
if [ "${1:-}" = --linard ]; then
    docker exec "$server" logger -t sshd-session "Accepted publickey for linard from the rehearsal"
    docker exec "$server" logger -t sudo "  linard : TTY=pts/0 ; USER=root ; COMMAND=rehearsal"
    shift
fi
folder=${1:-server}
dir=$(docker exec "$server" mktemp -d /root/bundle.XXXXXX)
tar c --owner=root --group=root -C "$(dirname "$folder")" "$(basename "$folder")" | docker exec -i "$server" tar x -C "$dir"
watch=$(mktemp)
(while :; do
    echo "$(date +%s%3N) $(docker exec "$server" curl -s -o /dev/null -m 1 -w '%{http_code}' localhost/version || true)"
    sleep 0.2
done > "$watch") &
watcher=$!
code=0
docker exec "$server" bash "$dir/$(basename "$folder")/setup.sh" || code=$?
kill "$watcher"
awk '$2 != 200 { if (!from) from = $1; to = $1 } END { printf "away: %.1f s\n", (to - from) / 1000 }' "$watch"
rm -f "$watch"
exit "$code"

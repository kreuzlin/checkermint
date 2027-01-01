#!/bin/bash
# Back to the image in compose.yaml with the backup named in before-update, after a new
# image that did not work; setup.sh runs it once the compose.yaml from before is back.
# The Forgejo documentation does not promise that an older version runs on a database a
# newer one has opened, so its data comes from the backup made right before. The data of
# the failed version is copied into a volume of its own, <volume>_failed-<time>, which
# stays until the cause is known.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
if [ ! -s before-update ]; then
  # Only settings had changed, or the image did not even arrive.
  start
  exit
fi
dump=$(cat before-update)
tar -tzf "$dump" forgejo-db.sql app.ini > /dev/null
image=$(wanted_image)
# Not during a restore test.
exec 9> "$RESTORE_LOCK"
flock -w 600 9 || { echo "a restore test does not end" >&2; exit 1; }

kept="${VOLUME}_failed-$(date +%Y%m%d-%H%M%S)"
count() { docker run "${SMALL[@]}" -v "$1":/var/lib/gitea:ro --entrypoint sh "$image" -c 'find /var/lib/gitea | wc -l'; }
echo "Forgejo: back to $image with $dump; the data of the failed version stays in $kept"
compose rm -f -s forgejo
docker volume create "$kept" > /dev/null
docker run "${SMALL[@]}" -v "$VOLUME":/from:ro -v "$kept":/var/lib/gitea --entrypoint sh "$image" \
    -c 'cp -a /from/. /var/lib/gitea/'
[ "$(count "$VOLUME")" = "$(count "$kept")" ] || { echo "the copy is not complete, nothing was emptied" >&2; exit 1; }
# The volume itself stays; only its content is replaced.
docker run "${SMALL[@]}" -v "$VOLUME":/var/lib/gitea --entrypoint sh "$image" \
    -c 'find /var/lib/gitea -mindepth 1 -delete'
"$LIB/restore.sh" "$dump" "$VOLUME"
start
rm -f before-update

#!/bin/bash
# Restore test (docs/deployment.md, "Backups and restore"); changes nothing on
# the live site. `<name> restore-test` starts it.
#
# Restores the newest dump into a throwaway PostgreSQL container of the same
# image as the live database (no network, at most 256 MB of memory) and compares
# the rows of every table with the live database. Uploaded files are not in the
# dump; with media_backup=yes in site.sh backups/media.tar is unpacked and every file
# compared with the live one, otherwise only the UpCloud backup of the disk holds them.
# The container, its volume and the temporary files are removed in every case,
# also after an error, a time limit or a lost connection; leftovers of an earlier
# run that was killed are removed at the start.
# The last lines read "Restore matches the live database: yes" and "Media matches the
# live site: yes" (exit 0) or "... no" (exit 1).
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

# Tables left out of the comparison, because mere visits change them:
#   django_session  a visit can start a session; expired ones are removed
# and the tables of restore_skip in site.sh, for the same reason.
SKIP="django_session${restore_skip:+ $restore_skip}"

dump=$(find backups -name 'db-*.dump' -printf '%T@ %p\n' 2> /dev/null | sort -n | tail -n 1 | cut -d' ' -f2-)
[ -n "$dump" ] && [ -f "$dump" ] || { echo "No database dump in backups/" >&2; exit 1; }
image=$(sed -n '/^  db:/,/^  [a-z]/s/^ *image: *//p' "$LIB/compose.yaml" | head -n 1)
[ -n "$image" ] || { echo "No image of the service db in compose.yaml" >&2; exit 1; }

# One run at a time; then everything labelled restore-test is a leftover.
exec 9> "$RESTORE_LOCK"
flock -n 9 || { echo "Another restore test is running" >&2; exit 1; }
label=$name-restore-test
leftovers() {
    docker ps -aq --filter "label=$label" | xargs -r docker rm -f -v > /dev/null
    docker volume ls -q --filter "label=$label" | xargs -r docker volume rm > /dev/null
    rm -rf "/tmp/$label".*/
}
leftovers
container="$label-$$"
tmp=$(mktemp -d "/tmp/$label.XXXXXX")
trap leftovers EXIT
trap 'exit 1' HUP INT TERM PIPE

# shellcheck disable=SC2086 # one word per table
skip=$(printf "'%s'," $SKIP)
COUNT_SQL="SELECT table_name || ' ' || (xpath('/row/c/text()',
  query_to_xml(format('SELECT count(*) AS c FROM public.%I', table_name),
  false, true, '')))[1]::text FROM information_schema.tables
  WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
  AND table_name NOT IN (${skip%,}) ORDER BY 1"

echo "Database: restoring $dump ($(du -k "$dump" | cut -f1) KB) into a throwaway $image container"
# The data directory is a labelled volume of its own, so that it is removed too.
docker volume create --label "$label" "$container" > /dev/null
docker run -d --name "$container" --label "$label" --network none \
    --user 999:999 --cap-drop ALL --security-opt no-new-privileges \
    --mount "type=volume,source=$container,target=/var/lib/postgresql" \
    --memory 256m --memory-swap 256m -e POSTGRES_PASSWORD=restore-test \
    "$image" > /dev/null
# The image starts a temporary server to initialise, then the real one.
ready=""
for _ in $(seq 1 120); do
    if docker logs "$container" 2>&1 | grep -q "init process complete" &&
        docker exec "$container" pg_isready -U postgres -q 2> /dev/null; then
        ready=1
        break
    fi
    sleep 1
done
[ -n "$ready" ] || { echo "The throwaway PostgreSQL did not start" >&2; exit 1; }
docker exec "$container" createdb -U postgres restored
docker exec -i "$container" pg_restore -U postgres -d restored --no-owner \
    --no-privileges --exit-on-error < "$dump"
docker exec "$container" psql -U postgres -d restored -At -c "$COUNT_SQL" > "$tmp/restored.txt"
# shellcheck disable=SC2016 # expanded in the container
compose exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -At -c "$0"' \
    "$COUNT_SQL" > "$tmp/live.txt"
echo "  $(wc -l < "$tmp/restored.txt") tables, $(awk '{s += $2} END {print s + 0}' "$tmp/restored.txt") rows; left out: $SKIP"
good=yes
if diff "$tmp/live.txt" "$tmp/restored.txt" > "$tmp/diff.txt"; then
    echo "Restore matches the live database: yes"
else
    echo "Differences in rows per table (< live, > restored):"
    grep '^[<>]' "$tmp/diff.txt"
    echo "Restore matches the live database: no"
    good=no
fi
if [ "$media_backup" = yes ]; then
    # Names of uploaded files do not go to the output.
    echo "Media: extracting backups/media.tar"
    mkdir "$tmp/media"
    tar -C "$tmp/media" -xf backups/media.tar
    (cd "$tmp/media" && find . -type f -exec sha256sum {} + | sort -k 2) > "$tmp/media-restored.txt"
    compose exec -T web sh -c 'cd /app/media && find . -type f -exec sha256sum {} + | sort -k 2' \
        < /dev/null > "$tmp/media-live.txt"
    echo "  $(wc -l < "$tmp/media-restored.txt") files"
    if cmp -s "$tmp/media-live.txt" "$tmp/media-restored.txt"; then
        echo "Media matches the live site: yes"
    else
        echo "Media matches the live site: no"
        good=no
    fi
fi
[ "$good" = yes ]

#!/bin/sh
# Restore test (ADR 0017):
#   scripts/test-restore.sh [<dump> [<media.tar>]]   (default: the newest)
# Restores the latest backup into throwaway
# containers and compares it with the running site. Changes nothing on the
# live database or the media volume. Run right after scripts/backup.sh –
# anything changed on the site in between shows up as a difference.
# The throwaway PostgreSQL has no network and at most 256 MB of memory. It,
# its volume and the temporary files are removed in every case, also after an error,
# Ctrl-C or a lost connection; leftovers of an earlier run that was killed
# are removed at the start.
# APP_DIR overrides the checkout directory (default: the script's parent).
set -eu
cd "${APP_DIR:-$(dirname "$0")/..}"

# Tables left out of the comparison, because mere visits change them:
#   django_session  a visit can start a session; expired ones are removed
SKIP="django_session"

compose() { docker compose -f compose.prod.yaml "$@"; }
# Newest by modification time (names with and without time of day exist).
# shellcheck disable=SC2012 # the names hold no spaces
dump=${1:-$(ls -t backups/db-*.dump 2>/dev/null | head -n 1)}
media=${2:-backups/media.tar}
[ -n "$dump" ] && [ -f "$dump" ] || { echo "No database dump in backups/" >&2; exit 1; }
[ -f "$media" ] || { echo "No $media" >&2; exit 1; }

# One run at a time; then everything labelled restore-test is a leftover.
exec 9< backups
flock -n 9 || { echo "Another restore test is running" >&2; exit 1; }
leftovers() {
    docker ps -aq --filter label=checkermint-restore-test | xargs -r docker rm -f -v > /dev/null
    docker volume ls -q --filter label=checkermint-restore-test | xargs -r docker volume rm > /dev/null
    rm -rf /tmp/checkermint-restore-test.*/
}
leftovers
name="checkermint-restore-test-$$"
tmp=$(mktemp -d /tmp/checkermint-restore-test.XXXXXX)
trap leftovers EXIT
trap 'exit 1' HUP INT TERM PIPE

# Rows per table, in the database the given command connects to.
# shellcheck disable=SC2086 # one word per table
skip=$(printf "'%s'," $SKIP)
COUNT_SQL="SELECT table_name || ' ' || (xpath('/row/c/text()',
  query_to_xml(format('SELECT count(*) AS c FROM public.%I', table_name),
  false, true, '')))[1]::text FROM information_schema.tables
  WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
  AND table_name NOT IN (${skip%,}) ORDER BY 1"

echo "Database: restoring $dump into a temporary PostgreSQL container"
# The data directory is a labelled volume of its own, so that it is removed too.
docker volume create --label checkermint-restore-test "$name" > /dev/null
docker run -d --name "$name" --label checkermint-restore-test --network none \
    --mount "type=volume,source=$name,target=/var/lib/postgresql" \
    --memory 256m --memory-swap 256m -e POSTGRES_PASSWORD=restore-test \
    postgres:18 >/dev/null
# The image starts a temporary server to initialise, then the real one.
ready=""
for _ in $(seq 1 120); do
    if docker logs "$name" 2>&1 | grep -q "init process complete" &&
        docker exec "$name" pg_isready -U postgres -q 2>/dev/null; then
        ready=1
        break
    fi
    sleep 1
done
[ -n "$ready" ] || { echo "The throwaway PostgreSQL did not start" >&2; exit 1; }
docker exec "$name" createdb -U postgres restored
docker exec -i "$name" pg_restore -U postgres -d restored --no-owner \
    --no-privileges --exit-on-error < "$dump"
docker exec "$name" psql -U postgres -d restored -At -c "$COUNT_SQL" \
    > "$tmp/db-restored.txt"
compose exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -At -c "$0"' \
    "$COUNT_SQL" > "$tmp/db-live.txt"
db_ok=yes
diff "$tmp/db-live.txt" "$tmp/db-restored.txt" || db_ok=no
echo "  $(wc -l < "$tmp/db-restored.txt") tables, $(awk '{s += $2} END {print s}' "$tmp/db-restored.txt") rows; left out: $SKIP"

echo "Media: extracting $media"
mkdir "$tmp/media"
tar -C "$tmp/media" -xf "$media"
(cd "$tmp/media" && find . -type f -exec sha256sum {} + | sort -k 2) \
    > "$tmp/media-restored.txt"
compose exec -T web sh -c 'cd /app/media && find . -type f -exec sha256sum {} + | sort -k 2' \
    > "$tmp/media-live.txt"
media_ok=yes
diff "$tmp/media-live.txt" "$tmp/media-restored.txt" || media_ok=no
echo "  $(wc -l < "$tmp/media-restored.txt") files"

echo "Database matches the live site: $db_ok"
echo "Media matches the live site: $media_ok"
[ "$db_ok" = yes ] && [ "$media_ok" = yes ]

#!/bin/bash
# Nightly backup before the UpCloud backup (docs/deployment.md), by
# /etc/cron.d/<name>. Keeps the last KEEP_DAYS days in /var/lib/<name>/backups.
# The dumps hold personal data: only the service account reads them. Their names, times
# and sizes are visible, for the monitoring. With media_backup=yes in site.sh also
# media.tar, a copy of the uploaded files: only the newest, older states are in the
# UpCloud backups.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

KEEP_DAYS=14
file="$BACKUPS/db-$(date +%Y-%m-%d-%H%M%S).dump"

# Custom format: compressed, restorable with pg_restore.
# shellcheck disable=SC2016 # expanded in the container
compose exec -T db \
    sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom' \
    > "$file.tmp"
mv "$file.tmp" "$file"

find "$BACKUPS" -name 'db-*.dump' -mtime +"$KEEP_DAYS" -delete

if [ "$media_backup" = yes ]; then
    compose exec -T web tar -C /app/media -cf - . > "$BACKUPS/media.tar.tmp"
    mv "$BACKUPS/media.tar.tmp" "$BACKUPS/media.tar"
fi

#!/bin/bash
# Nightly backup of Forgejo, by /etc/cron.d/checkermint at 01:30, before the backup
# of Checkermint (02:00) and the UpCloud disk backup (02:15); install.sh makes one
# before every new image.
# Writes backups/forgejo-YYYY-MM-DD-HHMMSS.tar.gz with "forgejo dump": repositories,
# the database as SQL (forgejo-db.sql) and a file copy, app.ini (with the secrets),
# avatars and attachments. Keeps 14 days. Logs, search indexes and cached archives
# are left out; Forgejo rebuilds them.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

file="backups/forgejo-$(date +%Y-%m-%d-%H%M%S).tar.gz"
trap 'rm -f "$file.tmp"' EXIT
# forgejo dump fails while no repository exists yet (the folder is created
# with the first repository).
compose exec -T forgejo mkdir -p /var/lib/gitea/git/repositories </dev/null
compose exec -T forgejo forgejo dump --type tar.gz --file - \
    --skip-log --skip-index --skip-repo-archives --quiet </dev/null > "$file.tmp"
# An empty or broken archive must not replace a good one.
tar -tzf "$file.tmp" forgejo-db.sql app.ini > /dev/null
mv "$file.tmp" "$file"
find backups -name 'forgejo-*.tar.gz' -mtime +"${KEEP_DAYS:-14}" -delete
echo "Backup written: $file ($(du -h "$file" | cut -f1))"

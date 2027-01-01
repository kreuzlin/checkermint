#!/bin/bash
# Start Forgejo with the installed compose.yaml; setup.sh runs it when that file is new.
# Before a new image: a backup, whose name goes to the file before-update.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
before=$(running_image)
rm -f before-update
if [ -n "$before" ] && [ "$before" != "$(wanted_image)" ]; then
  echo "Forgejo: from $before to $(wanted_image)"
  # A day more, so that this backup does not push out a nightly one.
  KEEP_DAYS=15 "$LIB/backup.sh"
  find backups -name 'forgejo-*.tar.gz' | sort | tail -n 1 > before-update
fi
compose pull --quiet forgejo || { rm -f before-update; exit 1; }
start

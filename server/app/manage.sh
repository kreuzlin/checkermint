#!/bin/bash
# manage.py in the running web container, for the cron jobs and for Linard:
#   sudo -u <name>-run /usr/local/lib/<name>/manage.sh createsuperuser
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
if [ -t 0 ]; then
  compose exec web python manage.py "$@"
else
  compose exec -T web python manage.py "$@"
fi

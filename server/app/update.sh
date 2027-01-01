#!/bin/bash
# The newest version of the site now, also after a rollback; `<name> update`
# starts it. If it fails, deploy.sh goes back by itself.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
trap '' HUP PIPE
exec 9>"$DEPLOY_LOCK"
flock 9
pin_before=$(pinned)
rm -f "$PIN"
if ! DEPLOY_LOCKED=1 "$LIB/deploy.sh"; then
  [ -z "$pin_before" ] || echo "$pin_before" >"$PIN"
  exit 1
fi

#!/bin/bash
# Back to the version that was live before this one; `<name> rollback` starts it.
# The build sha-<commit> is pinned in the file pin: automatic updates of the site
# stop until `<name> update`. Migrations are not taken back.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
trap '' HUP PIPE
exec 9>"$DEPLOY_LOCK"
flock 9

now=$(compose exec -T web printenv APP_COMMIT 2>/dev/null </dev/null || tail -n 1 "$LIVE")
# The list up to where the running version came in, and of that the last other one.
earlier=$(awk -v now="$now" '{ line[NR] = $0; if ($0 == now) last = NR }
  END { for (i = 1; i < (last ? last : NR + 1); i++) print line[i] }' "$LIVE" | grep -vx "$now" || true)
before=$(printf '%s\n' "$earlier" | tail -n 1)
[[ "$before" =~ ^[0-9a-f]{40}$ ]] || { echo "rollback: no earlier version is known" >&2; exit 1; }

echo "rollback: from $now back to $before"
pin_before=$(pinned)
cp "$LIVE" "$LIVE.before"
echo "sha-$before" >"$PIN"
if DEPLOY_LOCKED=1 "$LIB/deploy.sh"; then
  printf '%s\n' "$earlier" >"$LIVE"
  rm -f "$LIVE.before"
  echo "rollback: done; automatic updates of the site stop until: $name update"
else
  if [ -n "$pin_before" ]; then echo "$pin_before" >"$PIN"; else rm -f "$PIN"; fi
  mv "$LIVE.before" "$LIVE"
  # The containers run under the name of their own version again.
  DEPLOY_LOCKED=1 DEPLOY_NO_PULL=1 "$LIB/deploy.sh" || true
  echo "rollback: FAILED, the version before this command runs" >&2
  exit 1
fi

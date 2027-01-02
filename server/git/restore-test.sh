#!/bin/bash
# Restore test; changes nothing on the live Forgejo. `checkermint-git restore-test`
# starts it.
# Restores the newest backup into a throwaway volume, starts a throwaway Forgejo on it
# (no network, no ports), waits for its healthcheck and compares users and the branches
# of every repository with the live one. Container and volume are removed afterwards in
# every case, also after an error or a time limit; leftovers of an earlier run that was
# killed are removed at the start.
# The last line must read "Restore matches the live Forgejo: yes".
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

dump=$(find backups -name 'forgejo-*.tar.gz' | sort | tail -n 1)
[ -n "$dump" ] || { echo "No backup in backups/" >&2; exit 1; }
image=$(wanted_image)

# One run at a time; then every forgejo-restore-test-* is a leftover.
exec 9> "$RESTORE_LOCK"
flock -n 9 || { echo "Another restore test is running" >&2; exit 1; }
leftovers() {
    docker ps -aq --filter name=forgejo-restore-test- | xargs -r docker rm -f -v > /dev/null
    docker volume ls -q --filter name=forgejo-restore-test- | xargs -r docker volume rm > /dev/null
    rm -f /tmp/forgejo-restore-test-*.live /tmp/forgejo-restore-test-*.restored
}
leftovers
name="forgejo-restore-test-$$"
volume="$name"
trap leftovers EXIT
trap 'exit 1' HUP INT TERM PIPE

echo "Backup: $dump"
"$LIB/restore.sh" "$dump" "$volume"

# With the settings of the live Forgejo, like a real restore: they go over those in the
# app.ini of the backup, with which a newer version may not start (#187). Read from a
# pipe, so that the two secrets among them are in no file and no argument.
settings() {
    docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' checkermint-git-forgejo-1 | grep '^FORGEJO__'
}
docker run -d --name "$name" --network none --cap-drop ALL --security-opt no-new-privileges \
    --env-file <(settings) \
    -v "$volume":/var/lib/gitea --memory 512m "$image" > /dev/null

ok=""
for _ in $(seq 1 60); do
    if docker exec "$name" curl -fsS -o /dev/null http://localhost:3000/api/healthz 2> /dev/null; then
        ok=1
        break
    fi
    sleep 2
done
if [ -z "$ok" ]; then
    echo "Restored Forgejo did not become healthy:" >&2
    docker logs --tail 30 "$name" >&2
    exit 1
fi
echo "Restored Forgejo is healthy."

# users: name and admin flag; repositories: every branch with its commit.
state() {
    $1 forgejo admin user list | awk 'NR > 1 { print "user", $2, $5 }'
    # shellcheck disable=SC2016 # expanded inside the container
    $1 sh -c 'cd /var/lib/gitea/git/repositories && for r in */*.git; do
        [ -d "$r" ] || continue
        git -C "$r" for-each-ref --format="repo $r %(refname) %(objectname)" refs/heads refs/tags
    done'
}
live=$(state "docker exec checkermint-git-forgejo-1")
restored=$(state "docker exec $name")

echo "Live:     $(printf '%s\n' "$live" | grep -c '^user') users, $(printf '%s\n' "$live" | grep '^repo' | cut -d' ' -f2 | sort -u | wc -l | tr -d ' ') repositories"
echo "Restored: $(printf '%s\n' "$restored" | grep -c '^user') users, $(printf '%s\n' "$restored" | grep '^repo' | cut -d' ' -f2 | sort -u | wc -l | tr -d ' ') repositories"
if [ "$live" = "$restored" ]; then
    echo "Restore matches the live Forgejo: yes"
else
    echo "Differences (< live, > restored):"
    printf '%s\n' "$live" > "/tmp/$name.live"
    printf '%s\n' "$restored" > "/tmp/$name.restored"
    diff "/tmp/$name.live" "/tmp/$name.restored" || true
    rm -f "/tmp/$name.live" "/tmp/$name.restored"
    echo "Restore matches the live Forgejo: no"
    exit 1
fi

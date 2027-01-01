#!/bin/bash
# In the throwaway server, after setup.sh: what claude may do and what not.
# usage: tools/rehearsal/try.sh
set -uo pipefail
if [ ! -d /usr/local/lib ] || [ -z "${1:-}" ]; then
    cd "$(dirname "$0")" || exit 1
    # shellcheck source=/dev/null
    . ../../server/site.sh
    cat try.sh try-more.sh 2>/dev/null | docker exec -i "$name-rehearsal" bash -s "$name"
    exit
fi
name=$1
cd /
failed=0
trap 'exit $failed' EXIT
as() { runuser -u claude -- "$@" </dev/null; }
yes() { local t=$1 out; shift; if out=$(as "$@" 2>&1); then echo "ok    $t"; else echo "WRONG $t: $out"; failed=1; fi; }
no() { local t=$1; shift; if as "$@" >/dev/null 2>&1; then echo "WRONG $t"; failed=1; else echo "ok    refused: $t"; fi; }
run="$name-run"
no "sudo" sudo -n true
no "sudo as the service" sudo -n -u "$run" true
no "a shell of the service" sudo -n -u "$run" /bin/bash
no "docker" docker ps
no "the settings" cat "/etc/$name/env"
no "a dump" bash -c "cat /var/lib/$name/backups/*.dump"
no "the old checkout" ls "/srv/$name"
no "writing a script" bash -c "echo >> /usr/local/lib/$name/deploy.sh"
no "writing a job" bash -c "echo >> /etc/cron.d/$name"
no "changing the pin" bash -c "echo x > /var/lib/$name/pin"
no "another argument" sudo -n -u "$run" "/usr/local/bin/$name" logs web extra
no "another container" sudo -n -u "$run" "/usr/local/bin/$name" logs other
no "one argument with a space" sudo -n -u "$run" "/usr/local/bin/$name" "logs web"
echo 'id > /tmp/it-ran' > /tmp/x; chmod 644 /tmp/x
as env BASH_ENV=/tmp/x PATH="/tmp:$PATH" sudo -n -E -u "$run" "/usr/local/bin/$name" status >/dev/null 2>&1
no "code through a variable of bash" grep "$run" /tmp/it-ran
rm -f /tmp/it-ran
no "holding the lock" flock -n "/var/lib/$name/deploy.lock" true
no "a script directly" sudo -n -u "$run" "/usr/local/lib/$name/manage.sh" shell
no "the command itself with another word" "$name" shell
yes "names and sizes of the dumps" bash -c "stat -c '%n %s' /var/lib/$name/backups/*.dump"
yes "status" "$name" status
yes "logs web" "$name" logs web
yes "logs db" "$name" logs db
yes "restore test" "$name" restore-test
yes "update" "$name" update
echo "--- status"
as "$name" status

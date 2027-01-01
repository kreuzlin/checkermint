# shellcheck shell=bash disable=SC2154
# What try.sh tries on this server besides: Forgejo and the simulator.
no "the settings of Forgejo" cat /etc/checkermint-git/env
no "a backup of Forgejo" bash -c 'cat /var/lib/checkermint-git/backups/*.tar.gz'
no "the uploaded files" cat /var/lib/checkermint/backups/media.tar
no "the old checkout of Forgejo" ls /srv/checkermint-git
no "an account in Forgejo" sudo -n -u "$run" /usr/local/lib/checkermint-git/create-participant.sh someone
no "a password in Forgejo" sudo -n -u "$run" /usr/local/lib/checkermint-git/new-password.sh linard
no "another command for Forgejo" checkermint-git update
no "a log with an argument" sudo -n -u "$run" /usr/local/bin/checkermint-git logs forgejo
yes "logs sim" "$name" logs sim
yes "Forgejo: status" checkermint-git status
yes "Forgejo: logs" checkermint-git logs
yes "Forgejo: restore test" checkermint-git restore-test
yes "the simulator through Caddy" curl -fsS -o /dev/null --resolve sim.test:80:127.0.0.1 http://sim.test/
yes "Forgejo through Caddy" curl -fsS -o /dev/null --resolve git.test:80:127.0.0.1 http://git.test/user/login
as checkermint-git status

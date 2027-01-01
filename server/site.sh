# shellcheck shell=bash disable=SC2034
# What is different on this web server; server/setup.sh, server/access/access.sh and
# the scripts in server/app/ read it. Installed as /usr/local/lib/checkermint/site.sh.
name=checkermint            # project, Compose project, folders and fixed command
service=checkermint-run     # runs the containers; nobody can log in as it
second=deploy               # the maintainer's key for new servers stays at this account
logs=(web caddy sim db)     # containers whose log the fixed command shows
# Made-up addresses, to check the Caddyfile.
caddy_test=(SITE_ADDRESS=example.test REDIRECT_ADDRESSES=www.example.test SIM_ADDRESS=sim.example.test
    GIT_ADDRESS=git.example.test UPLOAD_MAX_REQUEST_MB=100)
media_backup=yes            # uploads are only on this server: in the backup and the restore test
secrets=(/etc/checkermint-git/env /srv/checkermint-git)     # more that claude must not read

# The site check also asks for the simulator, when it has an address.
check_more() {
    local address
    address=$(address_of SIM_ADDRESS)
    case $address in "" | http://*.localhost) return 0 ;; esac
    fetch "$address" / -o /dev/null 2>/dev/null
}
# renew-secrets.sh also renews the one secret of Forgejo that may change.
more_secrets() { /usr/local/lib/checkermint-git/renew-token.sh; }

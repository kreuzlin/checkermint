#!/bin/bash
# A new one-time password for an account, to be changed at the next sign-in. For the
# maintainer, in a terminal:
#   sudo -u checkermint-run /usr/local/lib/checkermint-git/new-password.sh <nickname>
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
nick=${1:-}
if [ $# -ne 1 ] || ! [[ "$nick" =~ ^[a-z][a-z0-9-]{1,29}$ ]]; then
    echo "usage: new-password.sh <nickname>: 2-30 characters, a-z, 0-9 and -, starting with a letter" >&2
    exit 2
fi
# Easy to type: no 0/o, 1/l/i.
password=$(python3 -c 'import secrets; print("".join(secrets.choice("abcdefghjkmnpqrstuvwxyz23456789") for _ in range(10)))')
docker exec checkermint-git-forgejo-1 forgejo admin user change-password \
    --username "$nick" --password "$password" --must-change-password
echo "One-time password: $password   (hand it over on paper)"

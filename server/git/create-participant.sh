#!/bin/bash
# Create the account and the own repository of one participant (kreuzlin/checkermint-git,
# docs/operations.md, "Accounts for participants"). For the maintainer, in a terminal:
#   sudo -u checkermint-run /usr/local/lib/checkermint-git/create-participant.sh <nickname>
#
# - account <nickname>: no real name, email <nickname>@noreply.invalid (never
#   delivered), not publicly visible, one-time password that must be changed at the
#   first sign-in
# - private repository VRoboT/<nickname>: the participant writes, the team "Coaches"
#   reads and writes (it has every repository of the organisation), other participants
#   do not see it
# - member of the team "Teilnehmende" (read access to "beispiele")
#
# Prints the one-time password once, for the coach to hand over. Needs an admin token,
# asked for without showing it.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
# shellcheck source=SCRIPTDIR/api.sh
. "$LIB/api.sh"

nick=${1:-}
# Usable as user and repository name; the whole value, not one line of it.
if [ $# -ne 1 ] || ! [[ "$nick" =~ ^[a-z][a-z0-9-]{1,29}$ ]]; then
    echo "usage: create-participant.sh <nickname>: 2-30 characters, a-z, 0-9 and -, starting with a letter" >&2
    exit 2
fi

ask_token

# Easy to type: no 0/o, 1/l/i.
password=$(LC_ALL=C tr -dc 'abcdefghjkmnpqrstuvwxyz23456789' < /dev/urandom | head -c 10)

api POST /admin/users "{\"username\":\"$nick\",\"login_name\":\"$nick\",\"email\":\"$nick@noreply.invalid\",\"password\":\"$password\",\"must_change_password\":true,\"send_notify\":false,\"visibility\":\"private\",\"source_id\":0}" >/dev/null

api POST "/orgs/$FORGEJO_ORG/repos" "{\"name\":\"$nick\",\"description\":\"Code von $nick\",\"private\":true,\"default_branch\":\"main\",\"auto_init\":false}" >/dev/null
readme=$(printf '# Code von %s\n\nHier bewahrst du deine eigenen Programme auf. Nur du und die Coaches sehen dieses Repo.\n' "$nick" | base64 | tr -d '\n')
api POST "/repos/$FORGEJO_ORG/$nick/contents" "{\"branch\":\"main\",\"message\":\"Repo angelegt\",\"files\":[{\"operation\":\"create\",\"path\":\"README.md\",\"content\":\"$readme\"}]}" >/dev/null
api PUT "/repos/$FORGEJO_ORG/$nick/collaborators/$nick" '{"permission":"write"}' >/dev/null

participants=$(team_id Teilnehmende)
api PUT "/teams/$participants/members/$nick" >/dev/null

echo
echo "Account:          $nick"
echo "One-time password: $password   (must be changed at the first sign-in)"
echo "Repository:       $FORGEJO_ORG/$nick"

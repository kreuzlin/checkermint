# What create-participant.sh needs of the Forgejo API (sourced, not run).
#
# Requests go from inside the Forgejo container to http://localhost:3000, so
# they work without the public address. The admin token comes from the
# environment (FORGEJO_TOKEN) or is asked for without echo; it is passed to
# the container as an environment variable, never as an argument.
# shellcheck shell=bash

: "${FORGEJO_ORG:=VRoboT}"

ask_token() {
    if [ -z "${FORGEJO_TOKEN:-}" ]; then
        printf 'Forgejo access token (input hidden): ' >&2
        stty -echo
        read -r FORGEJO_TOKEN
        stty echo
        printf '\n' >&2
    fi
    test -n "$FORGEJO_TOKEN"
    export FORGEJO_TOKEN
}

# api METHOD PATH [JSON] – prints the response body and fails unless the
# status is 2xx. The status line goes to stderr.
api() {
    _method=$1
    _path=$2
    _body=${3:-}
    # shellcheck disable=SC2016 # expanded inside the container
    _out=$(printf '%s' "$_body" | compose exec -T -e FORGEJO_TOKEN \
        -e METHOD="$_method" -e APIPATH="$_path" -e HASBODY="${_body:+1}" forgejo sh -c '
        if [ -n "$HASBODY" ]; then set -- --data-binary @-; else set --; fi
        curl -sS -X "$METHOD" -w "\n%{http_code}" \
            -H "Authorization: token $FORGEJO_TOKEN" \
            -H "Content-Type: application/json" -H "Accept: application/json" \
            "$@" "http://localhost:3000/api/v1$APIPATH"')
    _status=$(printf '%s' "$_out" | tail -n 1)
    printf '%s' "$_out" | sed '$d'
    echo "$_method $_path -> $_status" >&2
    case $_status in
        2??) return 0 ;;
        *) return 1 ;;
    esac
}

# team_id NAME – id of a team of the organisation.
team_id() {
    api GET "/orgs/$FORGEJO_ORG/teams/search?q=$1" |
        python3 -c 'import json,sys
name=sys.argv[1]
for t in json.load(sys.stdin)["data"]:
    if t["name"] == name:
        print(t["id"])
        break
else:
    sys.exit("team not found: " + name)' "$1"
}

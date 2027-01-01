#!/bin/bash
# New secrets for this server, made on it: the secret key of Django, the password of
# the database and what random_keys in site.sh names. Only the password of the mailbox
# is asked for, because it comes from the mail provider; nothing is shown. Run by the
# maintainer, as root, in a terminal (docs/deployment.md, "New secrets"):
#   sudo /usr/local/lib/<name>/renew-secrets.sh
# The mail password is tried at the mail server before anything changes. If the site
# does not answer with the new secrets, the old ones come back.
# Whoever is signed in on the site signs in again afterwards.
set -euo pipefail
{
export LC_ALL=C.UTF-8
umask 077
LIB=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
random_keys=()
# shellcheck disable=SC2329 # called at the end
more_secrets() { :; }
# shellcheck source=SCRIPTDIR/../site.sh
. "$LIB/site.sh"
[ "$(id -u)" -eq 0 ] || { echo "run this with sudo" >&2; exit 1; }
[ -t 0 ] || [ -n "${REHEARSAL:-}" ] || { echo "run this in a terminal (ssh -t)" >&2; exit 1; }
env=/etc/$name/env
before=$env.before
work=$(mktemp -d /run/renew-secrets.XXXXXX)      # in memory
trap 'rm -rf "$work"' EXIT
trap 'echo "stopped" >&2; exit 1' INT TERM
# Nobody deploys meanwhile.
exec 9<>"/var/lib/$name/deploy.lock"
flock -w 900 9 || { echo "a deploy does not end, nothing changed" >&2; exit 1; }
[ ! -e "$before" ] || { echo "$before is left from a run that broke off: look first, nothing changed" >&2; exit 1; }

# values <env file>: what Compose reads in it, as JSON. It writes $ as $$.
values() {
    sed "s#^\( *env_file: \).*#\1$1#" "$LIB/compose.yaml" |
        docker compose --env-file "$1" -f - config --format json |
        python3 -c '
import json, sys
read = json.load(sys.stdin)["services"]["web"]["environment"]
json.dump({key: (value or "").replace("$$", "$") for key, value in read.items()}, sys.stdout)'
}
values "$env" > "$work/old.json"

mail=""
if python3 -c 'import json, sys; e = json.load(open(sys.argv[1])); sys.exit(not (e.get("EMAIL_HOST") and e.get("EMAIL_HOST_USER")))' "$work/old.json"; then
    echo "New password of the mailbox (not shown; Enter alone keeps the present one):"
    IFS= read -rs mail
    echo
fi
printf %s "$mail" > "$work/mail"

# The new file: the same lines, with new values for these names.
python3 - "$env" "$work" "${random_keys[@]}" <<'PY'
import json, re, secrets, sys
from urllib.parse import urlsplit, urlunsplit
env, work, *more = sys.argv[1:]
old = json.load(open(f"{work}/old.json"))
mail = open(f"{work}/mail").read()
password = secrets.token_urlsafe(36)
url = urlsplit(old["DATABASE_URL"])
host = url.netloc.rpartition("@")[2]
new = {"SECRET_KEY": secrets.token_urlsafe(50), "POSTGRES_PASSWORD": password,
       "DATABASE_URL": urlunsplit(url._replace(netloc=f"{url.username}:{password}@{host}"))}
new.update({key: secrets.token_urlsafe(32) for key in more})
if mail:
    new["EMAIL_HOST_PASSWORD"] = mail
lines = open(env, encoding="utf-8").read().splitlines()
def quoted(value):
    if re.fullmatch(r"[\w.:/@+-]*", value, re.ASCII):
        return value
    if "'" not in value and "\\" not in value:
        return f"'{value}'"
    return '"' + re.sub(r'(["\\$])', r"\\\1", value) + '"'
for key, value in new.items():
    lines = [line for line in lines if not re.match(rf"\s*(export\s+)?{key}\s*=", line)]
    lines.append(f"{key}={quoted(value)}")
open(f"{work}/env", "w", encoding="utf-8").write("\n".join(lines) + "\n")
wanted = {**old, **new}
json.dump(wanted, open(f"{work}/wanted.json", "w"))
PY
# Compose must read exactly these values.
values "$work/env" > "$work/new.json" 2>/dev/null || true
python3 - "$work" <<'PY' 2>/dev/null || { echo "the new settings are not read as they were written, nothing changed" >&2; exit 1; }
import json, sys
a, b = (json.load(open(f"{sys.argv[1]}/{n}.json")) for n in ("new", "wanted"))
sys.exit(a != b)
PY
if [ -n "$mail" ]; then
    python3 - "$work/new.json" <<'PY' || { echo "the mail server does not take this password, nothing changed" >&2; exit 1; }
import json, smtplib, ssl, sys
e = json.load(open(sys.argv[1]))
yes = lambda name: e.get(name, "").lower() in ("true", "on", "ok", "y", "yes", "1")
host, context = e["EMAIL_HOST"], ssl.create_default_context()
try:
    if yes("EMAIL_USE_SSL"):
        server = smtplib.SMTP_SSL(host, int(e.get("EMAIL_PORT") or 465), timeout=20, context=context)
    else:
        server = smtplib.SMTP(host, int(e.get("EMAIL_PORT") or 587), timeout=20)
        server.starttls(context=context)
    with server:
        server.login(e["EMAIL_HOST_USER"], e["EMAIL_HOST_PASSWORD"])
except (OSError, smtplib.SMTPException) as error:
    sys.exit(f"mail server: {type(error).__name__}")
print("The mail server takes the password.")
PY
fi

# use <env file> <json>: this password for the database, these settings for the site.
use() {
    python3 - "$2" <<'PY' | docker exec -i "$name-db-1" sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' > /dev/null || return 1
import json, sys
from urllib.parse import unquote, urlsplit
url = urlsplit(json.load(open(sys.argv[1]))["DATABASE_URL"])
quoted = unquote(url.password).replace("'", "''")
print(f"ALTER USER \"{unquote(url.username)}\" PASSWORD '{quoted}';")
PY
    install -m 640 -o root -g "$service" "$1" "$env.new" && mv "$env.new" "$env" &&
        (cd / && runuser -u "$service" -- env DEPLOY_LOCKED=1 DEPLOY_NO_PULL=1 RECREATE="db web" "$LIB/deploy.sh" 9>&-) \
            > "$work/log" 2>&1
}
cp -p "$env" "$before"
echo "Changing the secrets; the site is away for some seconds ..."
if use "$work/env" "$work/new.json"; then
    rm -f "$before"
    echo "Done: the site answers with the new secrets, the old ones are gone."
else
    echo "The site does not answer with the new secrets; the old ones come back ..." >&2
    if use "$before" "$work/old.json"; then
        rm -f "$before"
        echo "The old secrets are in place, the site answers." >&2
    else
        echo "That did NOT work. The old settings are in $before." >&2
        tail -n 20 "$work/log" >&2
    fi
    exit 1
fi
more_secrets
exit
}

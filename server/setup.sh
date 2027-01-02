#!/bin/bash
# Bring the web server into the state this folder describes: who gets in, the
# containers, the scripts, the jobs. Runs as root from a copy of the folder server/,
# by `pam deploy <name>`, which the maintainer approves; safe to run as often as you
# like: a second run changes nothing and says so.
# The code of the site is not here: it comes as an image (docs/deployment.md).
# What it expects on a new server: docs/deployment.md, sections 1 to 3.
# The same file for every web server (kreuzlin/playbook templates/web-server); what
# differs is in site.sh, and for a second application in more.sh.
set -euo pipefail
export LC_ALL=C.UTF-8
umask 022

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "$(id -u)" -eq 0 ] || { echo "setup.sh: run as root" >&2; exit 1; }

caddy_test=()
# shellcheck source=SCRIPTDIR/site.sh
. "$here/site.sh"
project=$name
lib=/usr/local/lib/$project
state=/var/lib/$project
env=/etc/$project/env
kept=/var/lib/$project-setup    # what was installed before, for the way back
old=/srv/$project               # the checkout of the first setup

changes=()
stop() { echo "setup.sh: STOPPED: $*" >&2; exit 1; }
# put <source> <target> <mode>: install a file of root if it differs; sets $changed.
put() {
    changed=no
    if ! cmp -s "$1" "$2" || [ "$(stat -c %a:%U:%G "$2")" != "$3:root:root" ]; then
        install -D -m "$3" -o root -g root "$1" "$2"
        changes+=("$2")
        changed=yes
    fi
}
# told <command>...: run it; its lines "changed: ..." go to the others.
told() {
    local output line
    output=$("$@")
    while read -r line; do
        case "$line" in
            "changed: "*) changes+=("${line#changed: }") ;;
            ?*) echo "$line" ;;
        esac
    done <<<"$output"
}
access() { told bash "$here/access/access.sh" "$@"; }
as_service() { (cd / && runuser -u "$service" -- env "$@"); }
# settings_for <file> <target>: the settings of an old .env, for root and the service
# account. The version comes from the file pin, not from the settings.
settings_for() {
    [ ! -s "$2" ] || return 0
    install -d -m 755 -o root -g root "$(dirname "$2")"
    (umask 077; grep -vE '^[A-Z_]*IMAGE_TAG=' "$1" > "$work/settings")
    install -m 640 -o root -g "$service" "$work/settings" "$2"
    changes+=("$2")
}
# rights_of <file>: settings are for root and the service account only.
rights_of() {
    [ "$(stat -c %a:%U:%G "$1")" != "640:root:$service" ] || return 0
    chown "root:$service" "$1"
    chmod 640 "$1"
    changes+=("rights of $1")
}
# for_root <folder>: an old checkout stays for the way back, for root only.
for_root() {
    chown -R -h root:root "$1"
    chmod 700 "$1"
    changes+=("$1 for root only")
}

# A second application of the same server (more.sh) hooks in here: before anything
# changes; with the locks held, before the site starts; to go back; after the site runs.
# If more_start fails, the site and its jobs are still installed, and the setup ends with
# an error before it takes any access away.
more_check() { :; }
more_move() { :; }
more_back() { :; }
more_start() { :; }
# shellcheck source=/dev/null
[ ! -e "$here/more.sh" ] || . "$here/more.sh"

for program in docker git curl flock python3 visudo; do
    command -v "$program" >/dev/null || stop "$program is missing (docs/deployment.md, section 1)"
done
[ -s "$env" ] || [ -s "$old/.env" ] || stop "$env is missing (docs/deployment.md, section 3)"

# Which state of this folder this is: the id Git gives it, as on GitHub. If the setup
# stops, `<name> status` shows it as tree_failed, so that nobody asks for the same again.
work=$(mktemp -d)
git init -q --bare "$work/tree.git"
git --git-dir "$work/tree.git" --work-tree "$here" -c core.autocrlf=false -c core.fileMode=true add -A -f .
git --git-dir "$work/tree.git" --work-tree "$here" write-tree > "$work/tree"
finish() {
    local code=$?
    if [ "$code" != 0 ] && [ -d "$lib" ]; then
        install -m 644 -o root -g root "$work/tree" "$lib/tree-failed" || true
    fi
    rm -rf "$work"
    exit "$code"
}
trap finish EXIT

# --- The new files must be readable for Compose and Caddy, before anything changes.
settings=$env
[ -s "$settings" ] || settings=$old/.env
sed "s#^\( *env_file: \).*#\1$settings#" "$here/app/compose.yaml" |
    docker compose --env-file "$settings" -f - config -q ||
    stop "Compose refuses server/app/compose.yaml"
caddy_image=$(sed -n '/^  caddy:/,/^  [a-z]/s/^ *image: *//p' "$here/app/compose.yaml")   # official or own
[ -n "$caddy_image" ] || stop "no image of caddy in compose.yaml"
docker run --rm --network none --cap-drop ALL --cap-add NET_BIND_SERVICE --security-opt no-new-privileges \
    "${caddy_test[@]/#/--env=}" -v "$here/app/Caddyfile:/etc/caddy/Caddyfile:ro" "$caddy_image" \
    caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 ||
    stop "Caddy refuses server/app/Caddyfile"
more_check

# --- Who gets in. Nothing is taken away before the site runs (the end of this file).
access install

# --- The account that runs the containers. The group docker means root, so nobody
# can log in as it, and what it runs belongs to root.
if ! id "$service" >/dev/null 2>&1; then
    useradd --system --user-group --no-create-home --home-dir "$state" \
        --shell /usr/sbin/nologin "$service"
    changes+=("user $service")
fi
if ! grep -qw docker <<<"$(id -nG "$service")"; then
    usermod -aG docker "$service"
    changes+=("$service in docker")
fi
install -d -m 755 -o "$service" -g "$service" "$state" "$state/backups"
install -d -m 700 -o root -g root "$kept"
install -d -m 755 -o root -g root "/etc/$project"

# --- From here on no deploy of the site runs at the same time.
# Nobody else may open the locks: who can read one can hold it.
[ -e "$state/deploy.lock" ] || install -m 600 -o "$service" -g "$service" /dev/null "$state/deploy.lock"
exec 8<>"$state/deploy.lock"
flock -w 900 8 || stop "a deploy of the site does not end"

# --- From the first setup (a checkout with jobs of the user deploy) to this one.
moving=no
if [ -d "$old/.git" ] && [ ! -e "$kept/moved" ]; then
    moving=yes
    if [ -e "/tmp/$project-deploy.lock" ]; then
        # Only read: in /tmp the kernel refuses root to open the file of another for writing.
        exec 7<"/tmp/$project-deploy.lock"
        flock -w 900 7 || stop "a deploy of the site does not end"
    fi
    if crontab -l -u deploy > "$kept/crontab-deploy.new" 2>/dev/null; then
        mv "$kept/crontab-deploy.new" "$kept/crontab-deploy"
        crontab -r -u deploy
        changes+=("crontab of deploy removed")
    fi
    settings_for "$old/.env" "$env"
    # Every dump, also those made by hand before a big step.
    for file in "$old"/backups/*.dump "$old"/backups/media.tar; do
        [ -f "$file" ] || continue
        install -p -m 600 -o "$service" -g "$service" "$file" "$state/backups/$(basename "$file")"
    done
    more_move
fi
rights_of "$env"

# --- The containers and the scripts, with the state before for the way back.
rm -rf "${kept:?}/lib"
[ ! -d "$lib" ] || cp -a "$lib" "$kept/lib"
restart=no recreate=""
for file in "$here"/app/* "$here/site.sh"; do
    name=$(basename "$file")
    mode=755
    case "$name" in compose.yaml|Caddyfile|common.sh|site.sh) mode=644 ;; esac
    if [ "$name" = command ]; then
        put "$file" "/usr/local/bin/$project" 755
    else
        put "$file" "$lib/$name" "$mode"
    fi
    [ "$changed" = no ] || case "$name" in
        compose.yaml) restart=yes ;;
        Caddyfile) restart=yes recreate=caddy ;;     # a mounted file: Compose does not notice it
    esac
done

# Caddy does not run as root: its certificates belong to the user of compose.yaml.
caddy_user=$(sed -n '/^  caddy:/,/^  [a-z]/s/^ *user: "\([0-9:]*\)".*/\1/p' "$here/app/compose.yaml")
[[ "$caddy_user" =~ ^[0-9]+:[0-9]+$ ]] || stop "no user of caddy in compose.yaml"
for volume in caddy_data caddy_config; do
    docker volume inspect "${project}_$volume" >/dev/null 2>&1 || docker volume create \
        --label "com.docker.compose.project=$project" --label "com.docker.compose.volume=$volume" \
        "${project}_$volume" >/dev/null
    place=$(docker volume inspect -f '{{.Mountpoint}}' "${project}_$volume")
    if [ -n "$(find "$place" \( ! -uid "${caddy_user%:*}" -o ! -gid "${caddy_user#*:}" \) -print -quit)" ]; then
        chown -R -h "$caddy_user" "$place"
        changes+=("owner of ${project}_$volume")
    fi
done

# A container that is new anyway reads the Caddyfile from its new place.
[ "$moving" = no ] || recreate=""
# --- Start what changed. If the site does not answer afterwards, everything is as before.
running=$(docker ps -q --filter "label=com.docker.compose.project=$project" | wc -l)
wanted=$(docker compose --env-file "$env" -f "$lib/compose.yaml" config --services | wc -l)
if [ "$restart" = yes ] || [ "$moving" = yes ] || [ "$running" -lt "$wanted" ]; then
    if ! as_service DEPLOY_LOCKED=1 RECREATE="$recreate" "$lib/deploy.sh" 8>&- 7>&-; then
        echo "setup.sh: the site does not run with the new files; going back" >&2
        if [ "$moving" = yes ]; then
            docker compose --project-directory "$old" -f "$old/compose.prod.yaml" up -d --force-recreate
            more_back
            [ ! -e "$kept/crontab-deploy" ] || crontab -u deploy "$kept/crontab-deploy"
        elif [ -d "$kept/lib" ]; then
            rm -rf "$lib"
            cp -a "$kept/lib" "$lib"
            mapfile -t services < <(docker compose --env-file "$env" -f "$lib/compose.yaml" config --services)
            as_service DEPLOY_LOCKED=1 RECREATE="${services[*]}" "$lib/deploy.sh" 8>&- 7>&- ||
                stop "going back did NOT work: $project status, $project logs web"
        fi
        stop "nothing was installed, the site runs as before"
    fi
    changes+=("containers checked with the new files")
fi
late=""
more_start || late="the second application does not run with its new files, see above; the site does"

# --- The jobs and the fixed commands, once the site runs.
put "$here/cron/$project" "/etc/cron.d/$project" 644
visudo -cqf "$here/sudo/commands" >/dev/null || stop "sudo refuses server/sudo/commands"
put "$here/sudo/commands" "/etc/sudoers.d/$project" 440
if [ "$moving" = yes ]; then
    # What moved is not kept twice.
    for file in "$old"/backups/*.dump "$old"/backups/media.tar; do
        if [ -e "$file" ] && cmp -s "$file" "$state/backups/$(basename "$file")"; then rm "$file"; fi
    done
    for_root "$old"
    touch "$kept/moved"
fi

# --- Updates of Docker by themselves; and what is installed, the settings, and every night the rights of claude,
# looked at by root. The results stay on the server, and only the maintainer gets them.
put "$here/apt/53-docker-updates" /etc/apt/apt.conf.d/53-docker-updates 644
audit=()
for file in "$here/access/access.sh" "$here/site.sh" "$here"/sudo/*; do
    audit+=("${file#"$here/"}=$file")
done
told bash "$here/security-agent/install.sh" "$project" adm "$here/security-rights.toml" "${audit[@]}"

[ -z "$late" ] || { printf 'changed: %s\n' "${changes[@]}"; stop "$late"; }

# --- Last, with everything running: no way to root besides those access.sh names.
access strip
access audit
put "$work/tree" "$lib/tree" 644
rm -f "$lib/tree-failed"

if [ ${#changes[@]} -eq 0 ]; then
    echo "setup.sh: done, nothing changed"
else
    printf 'changed: %s\n' "${changes[@]}"
    echo "setup.sh: done"
fi

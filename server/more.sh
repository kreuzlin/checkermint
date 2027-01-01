# shellcheck shell=bash disable=SC2154
# Forgejo, the second application on this server (server/git/, docs/deployment.md,
# section 10). server/setup.sh reads this file and calls the functions.
git_lib=/usr/local/lib/checkermint-git
git_state=/var/lib/checkermint-git
git_env=/etc/checkermint-git/env
git_old=/srv/checkermint-git        # the checkout of the first setup
git_moving=no
[ ! -d "$git_old/.git" ] || [ -e "$kept/git-moved" ] || git_moving=yes
git_service() { (cd / && runuser -u "$service" -- "$@"); }

more_check() {
    local settings=$git_env
    # Caddy of Checkermint and Forgejo meet here and nowhere else.
    docker network inspect forgejo-proxy >/dev/null 2>&1 ||
        docker network create --driver bridge --subnet 172.30.0.0/24 forgejo-proxy >/dev/null
    [ -s "$settings" ] || settings=$git_old/.env
    [ -s "$settings" ] || settings=/dev/null
    FORGEJO_SECRET_KEY=x FORGEJO_INTERNAL_TOKEN=x \
        docker compose --env-file "$settings" -f "$here/git/compose.yaml" config -q ||
        stop "Compose refuses server/git/compose.yaml"
}

more_move() {
    local file
    [ "$git_moving" = yes ] || return 0
    settings_for "$git_old/.env" "$git_env"
    install -d -m 755 -o "$service" -g "$service" "$git_state" "$git_state/backups"
    for file in "$git_old"/backups/forgejo-*.tar.gz; do
        [ -f "$file" ] || continue
        install -p -m 600 -o "$service" -g "$service" "$file" "$git_state/backups/$(basename "$file")"
    done
}

# git_answers: the sign-in page through Caddy, as a visitor sees it.
git_answers() {
    local address path=/user/login
    address=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$project-caddy-1" |
        sed -n 's/^GIT_ADDRESS=//p')
    for _ in $(seq 12); do
        case $address in
            http://*.localhost) return 0 ;;     # no address of its own
            http://*) curl -fsS -o /dev/null -m 10 --resolve "${address#http://}:80:127.0.0.1" "$address$path" && return 0 ;;
            *) curl -fsS -o /dev/null -m 10 --resolve "$address:443:127.0.0.1" "https://$address$path" && return 0 ;;
        esac
        sleep 5
    done 2>/dev/null
    echo "the sign-in page of Forgejo does not answer" >&2
    return 1
}

more_start() {
    local file name mode restart=no image secret
    install -d -m 755 -o "$service" -g "$service" "$git_state" "$git_state/backups"
    install -d -m 755 -o root -g root /etc/checkermint-git
    if [ ! -s "$git_env" ]; then
        # A new server: both secrets are made here and never shown.
        image=$(sed -n 's/^ *image: *//p' "$here/git/compose.yaml" | head -n 1)
        for name in SECRET_KEY INTERNAL_TOKEN; do
            secret=$(docker run --rm --network none --entrypoint forgejo "$image" generate secret "$name") || return 1
            [ -n "$secret" ] || return 1
            echo "FORGEJO_$name=$secret"
        done > "$work/git-env" || return 1
        install -m 640 -o root -g "$service" "$work/git-env" "$git_env"
        changes+=("$git_env")
    fi
    rights_of "$git_env"
    rm -rf "${kept:?}/git-lib"
    [ ! -d "$git_lib" ] || cp -a "$git_lib" "$kept/git-lib"
    for file in "$here"/git/*; do
        name=$(basename "$file")
        mode=755
        case "$name" in compose.yaml | common.sh | api.sh) mode=644 ;; esac
        if [ "$name" = command ]; then
            put "$file" /usr/local/bin/checkermint-git 755
        else
            put "$file" "$git_lib/$name" "$mode"
            if [ "$name" = compose.yaml ] && [ "$changed" = yes ]; then restart=yes; fi
        fi
    done
    [ "$git_moving" = no ] && [ -n "$(docker ps -q --filter name=^checkermint-git-forgejo-1$)" ] || restart=yes
    if [ "$restart" = yes ]; then
        if git_service "$git_lib/install.sh" && git_answers; then
            rm -f "$git_state/before-update"
            changes+=("Forgejo checked with the new files")
        else
            echo "setup.sh: Forgejo does not run with the new files; going back" >&2
            if [ "$git_moving" = yes ]; then
                docker compose --project-directory "$git_old" -f "$git_old/compose.yaml" up -d --force-recreate
            elif [ -d "$kept/git-lib" ]; then
                rm -rf "$git_lib"
                cp -a "$kept/git-lib" "$git_lib"
                git_service "$git_lib/rollback.sh" ||
                    echo "setup.sh: going back did NOT work: checkermint-git status, checkermint-git logs" >&2
            fi
            return 1
        fi
    fi
    if [ "$git_moving" = yes ]; then
        for file in "$git_old"/backups/forgejo-*.tar.gz; do
            if [ -e "$file" ] && cmp -s "$file" "$git_state/backups/$(basename "$file")"; then rm "$file"; fi
        done
        for_root "$git_old"
        touch "$kept/git-moved"
    fi
}

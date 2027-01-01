#!/bin/bash
# Who may log in on this web server and who may become root: linard, with a key that
# needs a finger for every use, and petrus, with a certificate for one command.
# claude has a key and a few fixed commands. Run as root by server/setup.sh.
# The same file for every web server (kreuzlin/playbook templates/web-server); what
# differs is in server/site.sh.
#
# usage: access.sh install   the accounts linard and claude, and the way in for
#                            petrus; the logins that exist stay as they are
#        access.sh guard     stop unless linard gets in and becomes root
#        access.sh strip     guard, then take the old account deploy away
#        access.sh audit     look for other ways to root; exit 1 if there is one
# Lines that begin with "changed: " say what was changed.
set -euo pipefail
export LC_ALL=C.UTF-8
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd /

user=claude
admin=linard
old=deploy
# From server/site.sh: name; service (runs the containers, nobody logs in as it);
# second (empty, or the account whose key may stay as it is); secrets (more files
# claude must not read).
name="" service="" second="" secrets=()
# shellcheck source=SCRIPTDIR/../site.sh
. "$here/site.sh"
project=$name
fixed=/etc/sudoers.d/$project           # the fixed commands of claude
if [ -n "$second" ] && [ "$second" != "$old" ]; then echo "access.sh: second can only be $old" >&2; exit 1; fi
groups=adm,systemd-journal              # all claude is in: reading the logs
state=/var/lib/web-access
ssh_dir=/etc/ssh/sshd_config.d

[ "$(id -u)" -eq 0 ] || { echo "access.sh: run as root" >&2; exit 1; }
install -d -m 700 -o root -g root "$state"

# put <source> <target> <mode>: install a file of root if it differs.
put() {
    if ! cmp -s "$1" "$2" || [ "$(stat -c %a:%U:%G "$2")" != "$3:root:root" ]; then
        install -D -m "$3" -o root -g root "$1" "$2"
        echo "changed: $2"
    fi
}

# settings_of <user>: what sshd applies to this user.
settings_of() { /usr/sbin/sshd -T -C "user=$1,host=x,addr=203.0.113.1"; }

# ssh_file <source> <user>...: install one file of settings. Taken back if sshd
# refuses it or if it changes how one of these users logs in.
ssh_file() {
    local source=$1 target before=() after name n=0
    target=$ssh_dir/$(basename "$source")
    shift
    cmp -s "$source" "$target" && return
    for name in "$@"; do before+=("$(settings_of "$name" | sort)"); done
    [ ! -e "$target" ] || cp -a "$target" "$state/before.conf"
    install -m 644 -o root -g root "$source" "$target"
    if /usr/sbin/sshd -t; then
        for name in "$@"; do
            after=$(settings_of "$name" | sort)
            # What the file is for may differ: root, and the trust in petrus.
            if [ "$(login_of <<<"$after")" != "$(login_of <<<"${before[n]}")" ]; then n=-1; break; fi
            n=$((n + 1))
        done
    else
        n=-1
    fi
    if [ "$n" = -1 ]; then
        if [ -e "$state/before.conf" ]; then mv "$state/before.conf" "$target"; else rm -f "$target"; fi
        echo "access.sh: $(basename "$source") was not taken: sshd refuses it, or it changes a login" >&2
        return 1
    fi
    rm -f "$state/before.conf"
    systemctl reload ssh.service 2>/dev/null || systemctl try-restart ssh.service
    echo "changed: $target"
}
login_of() {
    grep -E "^(passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|authorizedkeysfile|authenticationmethods|forcecommand|allowusers|denyusers|allowgroups|denygroups|usepam) "
}

do_install() {
    local name
    for name in "$admin" "$user"; do
        id "$name" >/dev/null 2>&1 && continue
        useradd --create-home --shell /bin/bash "$name"
        echo "changed: user $name, its password is locked"
    done
    if ! grep -qw sudo <<<"$(id -nG "$admin")"; then
        usermod -aG sudo "$admin"
        echo "changed: $admin in the group sudo"
    fi
    if [ "$(id -nG "$user" | tr ' ' '\n' | grep -vx "$user" | sort | paste -sd,)" != "$groups" ]; then
        usermod -G "$groups" "$user"
        echo "changed: groups of $user: $groups"
    fi
    [ "$(passwd -S "$user" | awk '{print $2}')" = L ] || usermod -L "$user"
    /usr/sbin/visudo -cqf "$here/sudo/admin" >/dev/null || { echo "access.sh: sudo refuses sudo/admin" >&2; return 1; }
    put "$here/sudo/admin" "/etc/sudoers.d/$admin" 440
    for name in "$admin" "$user"; do
        [ ! -s "$here/access/$name.keys" ] || put "$here/access/$name.keys" "/etc/ssh/login-keys/$name" 644
    done
    if [ -n "$second" ]; then
        /usr/sbin/visudo -cqf "$here/sudo/$second" >/dev/null || { echo "access.sh: sudo refuses sudo/$second" >&2; return 1; }
        put "$here/sudo/$second" "/etc/sudoers.d/$second" 440
        put "$here/access/$second.keys" "/etc/ssh/login-keys/$second" 644
    fi
    put "$here/pam/ca.pub" /etc/ssh/pam-ca.pub 644
    put "$here/pam/principals-root" /etc/ssh/pam-principals/root 644
    put "$here/pam/pam-target" /usr/local/sbin/pam-target 755
    install -d -m 700 -o root -g root /var/lib/pam-target
    if [ -e "$ssh_dir/01-only-these-users.conf" ]; then
        ssh_file "$here/ssh/00-access.conf" "$admin" "$user"
    elif id "$old" >/dev/null 2>&1; then
        ssh_file "$here/ssh/00-access.conf" "$old"
    else
        ssh_file "$here/ssh/00-access.conf"
    fi
    # Another file must not come first: petrus has to get in as root.
    grep -qx "permitrootlogin forced-commands-only" <<<"$(settings_of root)" ||
        { echo "access.sh: a file before 00-access.conf in $ssh_dir keeps petrus out" >&2; return 1; }
}

guard() {
    local wrong=() expires settings
    expires=$(getent shadow "$admin" | cut -d: -f8 || true)
    [ -z "$expires" ] || wrong+=("the account of $admin has an end date")
    grep -qw sudo <<<"$(id -nG "$admin" 2>/dev/null)" || wrong+=("$admin is not in the group sudo")
    cmp -s "$here/sudo/admin" "/etc/sudoers.d/$admin" || wrong+=("sudo does not know $admin")
    grep -qE '^[@#]includedir /etc/sudoers.d' /etc/sudoers || wrong+=("/etc/sudoers does not read sudoers.d")
    [[ "$(getent passwd "$admin" | cut -d: -f7)" == */bash ]] || wrong+=("$admin has no shell")
    ssh-keygen -lf "/etc/ssh/login-keys/$admin" >/dev/null 2>&1 || wrong+=("$admin has no key")
    settings=$(settings_of "$admin" || true)
    grep -qx "pubkeyauthentication yes" <<<"$settings" || wrong+=("sshd takes no key of $admin")
    grep -qx "authorizedkeysfile /etc/ssh/login-keys/%u" <<<"$settings" ||
        wrong+=("sshd looks for the key of $admin elsewhere")
    if grep -q "^allowusers " <<<"$settings" && ! grep -qx "allowusers $admin" <<<"$settings"; then
        wrong+=("sshd does not allow $admin")
    fi
    if grep -qE "^(allowgroups|denygroups|denyusers) " <<<"$settings"; then
        wrong+=("sshd allows or denies by name: check that $admin gets in")
    fi
    # Not only the settings: he was here, and was root. Noted once, because the
    # journal forgets.
    if [ ! -e "$state/admin-was-root" ]; then
        if [ -n "$(journalctl -q --no-pager -t sshd-session -g "Accepted publickey for $admin ")" ] &&
            grep -q "USER=root" <<<"$(journalctl -q --no-pager -t sudo -g "$admin")"; then
            touch "$state/admin-was-root"
        else
            wrong+=("$admin has not logged in with the key and used sudo yet")
        fi
    fi
    if [ ${#wrong[@]} -gt 0 ]; then
        echo "access.sh: stopped before taking anything away, or nobody could become root without petrus:" >&2
        printf '  %s\n' "${wrong[@]}" >&2
        return 1
    fi
}

strip() {
    guard
    ssh_file "$here/ssh/01-only-these-users.conf"
    guard
    # What an earlier setup left. All of it goes to root, nothing is deleted.
    local kept=$state/old file process ended=no
    install -d -m 700 "$kept"
    for file in ${second:-"/etc/sudoers.d/$old"} /etc/sudoers.d/90-cloud-init-users \
        "$ssh_dir/00-hardening.conf" /root/.ssh/authorized_keys "/home/$old/.ssh/authorized_keys"; do
        [[ "$file" == /* ]] && [ -e "$file" ] || continue
        mv "$file" "$kept/$(tr / _ <<<"${file#/}")"
        echo "changed: $file taken away"
    done
    if id "$old" >/dev/null 2>&1; then
        if [ "$(id -nG "$old")" != "$old" ]; then
            usermod -G "" "$old"
            echo "changed: $old in no group"
        fi
        [ "$(passwd -S "$old" | awk '{print $2}')" = L ] || usermod -L "$old"
        if [ -z "$second" ] && [ "$(getent passwd "$old" | cut -d: -f7)" != /usr/sbin/nologin ]; then
            usermod -L -s /usr/sbin/nologin "$old"
            echo "changed: $old has no shell"
        fi
        # A process keeps the groups it was started with. Only those of this machine:
        # a container may use the same number for its user. Once: the second key stays.
        [ -z "$second" ] || [ ! -e "$state/old-sessions-ended" ] || return 0
        for process in $(pgrep -u "$old" || true); do
            [ "$(readlink "/proc/$process/ns/pid")" = "$(readlink /proc/1/ns/pid)" ] || continue
            kill -KILL "$process" 2>/dev/null || true
            ended=yes
        done
        if [ "$ended" = yes ]; then
            echo "changed: every session of $old ended"
        fi
        touch "$state/old-sessions-ended"
    fi
}

# unowned: of the files on standard input, those no package brought.
unowned() {
    local file
    while read -r file; do
        dpkg -S "$file" >/dev/null 2>&1 || dpkg -S "${file#/usr}" >/dev/null 2>&1 ||
            dpkg -S "/usr$file" >/dev/null 2>&1 || echo "$file"
    done
}

audit() {
    local bad=() notes=() line mounts settings name
    found() { while read -r line; do [ -z "$line" ] || bad+=("$1: $line"); done; }
    note() { while read -r line; do [ -z "$line" ] || notes+=("$1: $line"); done; }
    mapfile -t mounts < <(findmnt -rno TARGET -t ext4,xfs,btrfs,vfat)

    local allowed="$admin${second:+|$second}" others
    # sudo: linard (and the second key), and the fixed commands as the service account, and nothing else
    found "sudo without a password" < <(grep -rnsE '^[^#]*(NOPASSWD|!authenticate)' \
        /etc/sudoers /etc/sudoers.d | grep -vE "^($fixed|/etc/sudoers.d/($allowed)):" || true)
    cmp -s "$here/sudo/admin" "/etc/sudoers.d/$admin" || bad+=("the rule of $admin is not the one of the repository")
    [ -z "$second" ] || cmp -s "$here/sudo/$second" "/etc/sudoers.d/$second" ||
        bad+=("the rule of $second is not the one of the repository")
    cmp -s "$here/sudo/commands" "$fixed" || bad+=("$fixed is not the file of the repository")
    if grep -vE "^(#|$|claude ALL=\($service\) NOPASSWD: /usr/local/bin/[a-z-]+( [a-z-]+)*$)" "$fixed"; then
        bad+=("$fixed allows more than fixed commands as $service")
    fi
    found "a sudo file of no package" < <(
        find /etc/sudoers.d -type f ! -path "$fixed" | grep -vE "^/etc/sudoers.d/($allowed)$" | unowned)
    if runuser -u "$user" -- sudo -n true >/dev/null 2>&1; then bad+=("sudo works for $user"); fi
    # groups, passwords, users
    found "group of $user" < <(
        id -nG "$user" | tr ' ' '\n' | grep -vxE "$user|${groups//,/|}" || true)
    found "in the group docker" < <(
        getent group docker | cut -d: -f4 | tr ',' '\n' | grep -vx "$service" || true)
    found "in the group sudo" < <(
        getent group sudo | cut -d: -f4 | tr ',' '\n' | grep -vxE "$allowed" || true)
    found "has a password" < <(
        passwd -S -a | awk '$2 == "P" { print $1 }')
    found "another user with the id 0" < <(awk -F: '$3 == 0 && $1 != "root" { print $1 }' /etc/passwd)
    [[ "$(getent passwd "$service" | cut -d: -f7)" == */nologin ]] || bad+=("$service has a shell")
    # SSH
    for name in "$user" "$admin" ${second:+"$second"} root; do
        settings=$(settings_of "$name")
        grep -qx "passwordauthentication no" <<<"$settings" || bad+=("sshd offers $name the password")
        grep -qx "kbdinteractiveauthentication no" <<<"$settings" ||
            bad+=("sshd offers $name keyboard-interactive")
        [ "$name" = root ] || grep -qx "authorizedkeysfile /etc/ssh/login-keys/%u" <<<"$settings" ||
            bad+=("$name can add a key to its own login")
    done
    grep -qx "authorizedkeysfile none" <<<"$settings" || bad+=("sshd takes a lasting key of root")
    grep -qx "permitrootlogin forced-commands-only" <<<"$settings" ||
        bad+=("root logs in without a forced command")
    others=$(grep "^allowusers " <<<"$settings" | cut -d' ' -f2- | tr ' ' '\n' | grep -vxE "$user|$allowed|root" || true)
    if ! grep -q "^allowusers " <<<"$settings" || [ -n "$others" ]; then
        bad+=("sshd lets in others than $user, ${allowed//|/, } and root")
    fi
    if [ -s /root/.ssh/authorized_keys ]; then bad+=("/root/.ssh/authorized_keys is not empty"); fi
    # what claude can write, and what it must not read
    while read -r line; do
        case "$line" in
            /etc/*|/usr/*|/opt/*|/boot/*|/srv/*|/root/*|/snap/*|/var/spool/cron/*|/var/lib/*)
                bad+=("$user can write $line") ;;
            *) notes+=("$user can write, root runs nothing there: $line") ;;
        esac
    done < <(runuser -u "$user" -- find "${mounts[@]}" -xdev \
        \( -path "/home/$user" -o -path /tmp -o -path /var/tmp -o -path /var/crash \) -prune -o \
        \( -type f -o -type d \) -writable -print 2>/dev/null || true)
    for name in "/etc/$project/env" /var/run/docker.sock /root "/srv/$project" "${secrets[@]}"; do
        if [ -e "$name" ] && runuser -u "$user" -- test -r "$name"; then bad+=("$user can read $name"); fi
    done
    found "root's settings point to the home of $user" < <(
        grep -rlsI "/home/$user" /etc /usr/local /var/spool/cron --exclude=passwd --exclude=passwd- || true
        find /etc /usr/local /var/spool/cron -lname "/home/$user*")
    found "a polkit rule of no package" < <(
        find /etc/polkit-1 /usr/share/polkit-1/rules.d /usr/local/share/polkit-1 /var/lib/polkit-1 \
            -type f 2>/dev/null | unowned)
    found "a setuid or setgid program of no package" < <(
        find "${mounts[@]}" -xdev -path /var/lib/docker -prune -o -path /var/lib/containerd -prune -o \
            -type f \( -perm -4000 -o -perm -2000 \) -print 2>/dev/null | sort -u | unowned)
    found "a crontab of a user" < <(find /var/spool/cron -type f 2>/dev/null)
    note "of no package" < <(
        find /etc/systemd/system /etc/cron* /etc/profile.d /etc/udev/rules.d /etc/apt/apt.conf.d \
            /etc/apt/sources.list.d /etc/ssh/sshd_config.d /etc/ld.so.conf.d /etc/pam.d /usr/local \
            -type f 2>/dev/null | sort | unowned)

    [ ${#notes[@]} -eq 0 ] || printf 'note: %s\n' "${notes[@]}"
    if [ ${#bad[@]} -gt 0 ]; then
        echo "access.sh: there is another way to root:" >&2
        printf '  %s\n' "${bad[@]}" >&2
        return 1
    fi
    echo "access.sh: no way to root besides $admin${second:+, the key of $second} and petrus"
}

case "${1:-}" in
    install) do_install ;;
    guard|strip|audit) "$1" ;;
    *) echo "usage: access.sh install | guard | strip | audit" >&2; exit 2 ;;
esac

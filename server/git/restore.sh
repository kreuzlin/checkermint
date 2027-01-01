#!/bin/bash
# Restore a backup into an EMPTY Docker volume, for restore-test.sh and rollback.sh:
#   restore.sh backups/forgejo-....tar.gz <volume>
# Builds a fresh SQLite database from forgejo-db.sql (the consistent SQL dump, not the
# file copy of the live database), then copies data and repositories into the volume
# with a throwaway container of the Forgejo image. Refuses a volume that already
# contains files, so it cannot overwrite live data by mistake.
set -eu
# shellcheck source=SCRIPTDIR/common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"
[ $# -eq 2 ] || { echo "usage: restore.sh <backup.tar.gz> <empty volume>" >&2; exit 2; }
dump=$1
volume=$2
test -f "$dump"
image=$(wanted_image)
test -n "$image"

work=$(mktemp -d /tmp/forgejo-restore.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM PIPE

tar -xzf "$dump" -C "$work"
test -f "$work/forgejo-db.sql"

# Fresh database from the SQL dump (python3 has SQLite built in).
rm -f "$work"/data/data/forgejo.db "$work"/data/data/forgejo.db-wal "$work"/data/data/forgejo.db-shm
# The dump uses unistr() (SQLite 3.50+); older SQLite versions, like the one
# of the server's python3, get the same function here.
python3 - "$work/forgejo-db.sql" "$work/data/data/forgejo.db" <<'EOF'
import re, sqlite3, sys
sql, db = sys.argv[1], sys.argv[2]

ESCAPE = re.compile(r"\\(\\|u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}|\+[0-9a-fA-F]{6}|[0-9a-fA-F]{4})")


def unistr(text):
    if text is None:
        return None

    def char(m):
        e = m.group(1)
        if e == "\\":
            return "\\"
        return chr(int(e.lstrip("uU+"), 16))

    return ESCAPE.sub(char, text)


con = sqlite3.connect(db)
con.create_function("unistr", 1, unistr, deterministic=True)
with open(sql, encoding="utf-8") as f:
    con.executescript(f.read())
con.commit()
con.close()
EOF

docker volume inspect "$volume" > /dev/null 2>&1 || docker volume create "$volume" > /dev/null
# Copy as the Forgejo user (1000) into the volume, only if it is empty.
mkdir -p "$work/repos"
tar -C "$work" -cf - data repos | docker run -i "${SMALL[@]}" \
    -v "$volume":/var/lib/gitea --entrypoint sh "$image" -c '
        set -e
        if [ -n "$(ls -A /var/lib/gitea)" ]; then
            echo "Volume is not empty, nothing restored." >&2
            exit 1
        fi
        mkdir -p /tmp/r /var/lib/gitea/git/repositories
        tar -xf - -C /tmp/r
        cp -a /tmp/r/data/. /var/lib/gitea/
        cp -a /tmp/r/repos/. /var/lib/gitea/git/repositories/
    '
echo "Restored $dump into volume $volume."

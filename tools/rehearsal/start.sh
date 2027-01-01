#!/bin/bash
# Start the throwaway server on a machine with Docker, in the state prepare.sh makes.
# usage: tools/rehearsal/start.sh; then tools/rehearsal/setup.sh, try.sh
# docker rm -f -v <name>-rehearsal takes it away again, with its volumes.
set -euo pipefail
cd "$(dirname "$0")"
name=""
# shellcheck source=/dev/null
. ../../server/site.sh
server=$name-rehearsal
docker build -q -t web-rehearsal .
docker rm -f -v "$server" >/dev/null 2>&1 || true
# Privileged for its own Docker; volumes, because overlayfs does not work on itself.
docker run -d --name "$server" --privileged --cgroupns=private --tmpfs /run --tmpfs /tmp:mode=1777 \
    -v /var/lib/docker -v /var/lib/containerd web-rehearsal
for _ in $(seq 60); do
    docker exec "$server" systemctl is-active docker ssh.socket cron >/dev/null 2>&1 && break
    sleep 1
done
docker exec "$server" update-alternatives --set sudo /usr/lib/cargo/bin/sudo
docker exec -i "$server" bash -s < prepare.sh

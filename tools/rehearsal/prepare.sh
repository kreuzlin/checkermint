#!/bin/bash
# In the throwaway server: the setup before ADR 0025, checkouts in /srv/checkermint and
# /srv/checkermint-git with jobs of the user deploy. Made-up values, no mail, plain HTTP
# for the site, http://sim.test and http://git.test.
set -euo pipefail
commit=16148f2a785a88c371c9f3a048d9a5c2cae0b6bf   # the last version of the old setup
git_commit=b4578ab3ccb4174cf08b9b774bddf1f34280f724
userdel -r ubuntu 2>/dev/null || true      # only the image has it
useradd -m -s /bin/bash deploy
usermod -aG sudo,docker deploy
echo "deploy ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/deploy
chmod 440 /etc/sudoers.d/deploy
printf 'PermitRootLogin no\nPasswordAuthentication no\nKbdInteractiveAuthentication no\n' \
    > /etc/ssh/sshd_config.d/00-hardening.conf
ssh-keygen -q -t ed25519 -N "" -f /root/old
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
install -m 600 -o deploy -g deploy /root/old.pub /home/deploy/.ssh/authorized_keys
install -d -m 700 /root/.ssh
install -m 600 /root/old.pub /root/.ssh/authorized_keys
install -d -o deploy -g deploy /srv/checkermint /srv/checkermint-git
docker network create --driver bridge --subnet 172.30.0.0/24 forgejo-proxy
# shellcheck disable=SC2016 # expanded as deploy
runuser -u deploy -- bash -euc '
    cd /srv/checkermint-git
    git clone -q https://github.com/kreuzlin/checkermint-git.git .
    git checkout -q -B main "$2"
    scripts/create-env.sh
    docker compose up -d --quiet-pull
    cd /srv/checkermint
    git clone -q https://github.com/kreuzlin/checkermint.git .
    git checkout -q -B main "$1"
    umask 077
    sed -e "s/^DEBUG=.*/DEBUG=false/" -e "s/^SITE_ADDRESS=.*/SITE_ADDRESS=:80/" \
        -e "s/^REDIRECT_ADDRESSES=.*/REDIRECT_ADDRESSES=:81/" -e "s/^SIM_ADDRESS=.*/SIM_ADDRESS=http:\/\/sim.test/" \
        -e "s/^GIT_ADDRESS=.*/GIT_ADDRESS=http:\/\/git.test/" -e "s/^SECRET_KEY=.*/SECRET_KEY=rehearsal-only/" .env.example > .env
    docker compose -f compose.prod.yaml up -d --quiet-pull
    (echo "0 2 * * * cd /srv/checkermint && scripts/backup.sh"
     echo "30 1 * * * cd /srv/checkermint-git && scripts/backup.sh") | crontab -
' old "$commit" "$git_commit"
sleep 15
# shellcheck disable=SC2016 # expanded as deploy
runuser -u deploy -- bash -euc '
    cd /srv/checkermint
    web() { docker compose -f compose.prod.yaml exec -T web "$@"; }
    web python manage.py migrate --noinput | tail -1
    web sh -c "mkdir -p media/photos && head -c 100000 /dev/urandom > media/photos/rehearsal.bin"
    docker compose -f compose.prod.yaml restart web
    scripts/backup.sh
    cd /srv/checkermint-git
    for _ in $(seq 60); do docker compose ps | grep -q "(healthy)" && break; sleep 2; done
    docker compose exec -T forgejo forgejo admin user create --admin --username linard \
        --email linard@noreply.invalid --password rehearsal-1 --must-change-password=false
    docker compose exec -T forgejo curl -fsS -u linard:rehearsal-1 -H "Content-Type: application/json" \
        -d "{\"name\":\"probe\",\"auto_init\":true,\"private\":true}" http://localhost:3000/api/v1/user/repos -o /dev/null
    scripts/backup.sh
    ls -l backups /srv/checkermint/backups'
for _ in $(seq 60); do curl -fsS -m 3 localhost/version && break; sleep 2; done

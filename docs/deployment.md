# Deployment and operations

How the production server runs https://checkermint.ch and the club's
Forgejo (section 10). Architecture and rationale: [`architecture.md`](architecture.md), ADRs 0005–0008
and 0025. Placeholders in examples: `<domain>`.

## Overview

**Code and machine are two things** (ADR 0025):

| | Code: the site | Machine: what runs it |
|---|---|---|
| What | the image from GHCR, built by CI from `main` | everything in `server/`: Compose file, Caddyfile, scripts, jobs, SSH, accounts; also packages and settings |
| How it gets there | by itself within a minute after CI (section 4) | `pam deploy checkermint`, approved by the maintainer (section 5) |
| Who decides | the merge to `main` | the maintainer, for each change |

On the server (UpCloud, Ubuntu 26.04 LTS, Docker Engine with the Compose
plugin) there is no checkout of this repository:

| Path | What |
|---|---|
| `/usr/local/lib/checkermint/` | Compose file, Caddyfile and scripts (`server/app/`), owned by root |
| `/usr/local/bin/checkermint` | the fixed commands (section 4) |
| `/etc/cron.d/checkermint`, `/etc/sudoers.d/checkermint` | the jobs and who may run the fixed commands |
| `/etc/checkermint/env` | the settings and all secrets, for root and the service account only |
| `/var/lib/checkermint/` | state: the pinned build, the versions that were live, the dumps and `media.tar` in `backups/` |
| the same with `checkermint-git` | Forgejo (section 10) |

Containers: `db` (PostgreSQL 18), `web` (Gunicorn), `caddy` (HTTPS), `sim` (GearsBot
simulator, static files, ADR 0019); Forgejo is a Compose project of its own (section 10). None of
them runs as root; all run without capabilities (Caddy keeps the one for the
ports 80 and 443), with a read-only image and `no-new-privileges`, and mount
nothing of the server but the Caddyfile.

Accounts:

| Account | For | Rights |
|---|---|---|
| `linard` | the maintainer | SSH key in the security chip of the Mac, a finger for every use; `sudo` |
| `claude` | Claude Code | SSH key; reads logs, runs the fixed commands; no `sudo`, no Docker |
| `deploy` | the maintainer's key for new servers | SSH key; `sudo`; no Docker; stays for now |
| `checkermint-run` | the jobs and the containers | no login; the group `docker` |
| `root` | `pam` | only with a certificate for a single approved command |

## 1. Server setup (once)

As root on a fresh server:

```bash
# Updates, automatic security updates (enabled by default once installed)
apt update && apt upgrade -y
apt install -y ufw unattended-upgrades git ca-certificates curl
# reboot if /var/run/reboot-required exists

# Time zone (cron times below are Swiss time)
timedatectl set-timezone Europe/Zurich

# Swap as a safety net (small servers have ~2 GB RAM)
fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
echo "/swapfile none swap sw 0 0" >> /etc/fstab
echo "vm.swappiness=10" > /etc/sysctl.d/99-swappiness.conf && sysctl -p /etc/sysctl.d/99-swappiness.conf

# Firewall
ufw allow OpenSSH && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 443/udp
ufw enable
```

Docker publishes ports past `ufw`; only Caddy publishes ports (80/443), so
this is fine – never publish the database or `web`.

Install Docker Engine from Docker's apt repository (docs.docker.com, "Install
Docker Engine on Ubuntu") and limit the size of the container logs in
`/etc/docker/daemon.json`, then `systemctl restart docker`:

```json
{
  "log-driver": "json-file",
  "log-opts": {"max-size": "10m", "max-file": "5"}
}
```

Reboot by itself at 05:00 when an update needs it (kernel, libc):

```bash
cat > /etc/apt/apt.conf.d/52unattended-upgrades-local <<'EOF'
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "05:00";
EOF
```

The accounts and the SSH settings come with `server/setup.sh` (section 3).

## 2. DNS

At the DNS provider: an `A` record (and `AAAA` only if the server has IPv6
configured) for the site's host name pointing to the server. Caddy can only
obtain the certificate once this record resolves. Watch out for wildcard
records and existing `AAAA` records that point elsewhere – they make some
clients reach the old host. Never touch `MX`, `SPF`, `DKIM` or `DMARC`
records as part of the website.

The GearsBot simulator (ADR 0019) needs its own `A` and `AAAA` record for
`SIM_ADDRESS` (Checkermint: `sim.checkermint.ch`, added by the maintainer
2026-11-21), pointing to the same server. Caddy gets its certificate on the
first request after the deploy.

Check the authoritative name servers directly (bypasses local caches):

```bash
dig +short <domain> A @<authoritative-name-server>
dig +short <domain> AAAA @<authoritative-name-server>
```

## 3. First deployment

As root, once, with the keys of the new server's users in `server/access/`:

```bash
install -d -m 755 /etc/checkermint
git clone https://github.com/kreuzlin/checkermint.git /root/checkermint
install -m 640 /root/checkermint/.env.example /etc/checkermint/env
```

Edit `/etc/checkermint/env` for production:

| Variable | Value |
|---|---|
| `SECRET_KEY` | new random key (see comment in `.env.example`) |
| `DEBUG` | `false` |
| `ALLOWED_HOSTS` | `<domain>` |
| `CSRF_TRUSTED_ORIGINS` | `https://<domain>` |
| `SITE_ADDRESS` | `<domain>` (`:80` for a test on the IP, see below) |
| `REDIRECT_ADDRESSES` | e.g. `www.<domain>`, or empty |
| `SIM_ADDRESS`, `SIMULATOR_URL`, `GIT_ADDRESS` | host names of the simulator and of Forgejo |
| `POSTGRES_PASSWORD` | new random password, same in `DATABASE_URL` |
| `EMAIL_*`, `DEFAULT_FROM_EMAIL` | SMTP server and the website's own mailbox |
| `DEPLOY_ALERT_RECIPIENTS` | who gets a mail when a deploy fails; empty = only the log |

Secrets are entered on the server by the maintainer, never passed through
chat, issues or the repo. Put passwords in **single quotes**
(`EMAIL_HOST_PASSWORD='...'`): Docker Compose interpolates `$` in unquoted
values. A password can be written without echoing it, e.g. with
the script under "New secrets".

**Before DNS points to the server**, test over plain HTTP on the IP: set
`SITE_ADDRESS=:80`, leave `REDIRECT_ADDRESSES` empty and add the IP to
`ALLOWED_HOSTS`. Do not set the domain earlier – Caddy would keep failing the
ACME challenge and can hit Let's Encrypt's rate limit for failed validations.
Once the authoritative name servers answer with the new IP, set
`SITE_ADDRESS=<domain>`, remove the IP from `ALLOWED_HOSTS` and recreate the
containers (see "Changing the settings"). Caddy obtains the certificate within
seconds.

The GHCR image must be pullable: make the package public (GitHub → package
settings → visibility) or `docker login ghcr.io` on the server with a
read-only token.

Then check that no placeholder secret is left (the first command must print
`0`), and only then install – PostgreSQL takes its password only when the
database volume is first created:

```bash
grep -c change-me /etc/checkermint/env
bash /root/checkermint/server/setup.sh     # accounts, files, jobs, containers
sudo -u checkermint-run /usr/local/lib/checkermint/manage.sh createsuperuser
```

The last step of `setup.sh` closes the ways the server came with and looks for
others (`server/access/access.sh strip` and `audit`). It stops there, before taking
anything away, until `linard` has logged in with the key and used `sudo` once: do
that and run it again. Remove `/root/checkermint` afterwards: from then on the files
come with section 5.

Check `https://<domain>/`, log in to `/admin/`.

Email: Hostpoint, `EMAIL_HOST=asmtp.mail.hostpoint.ch`, `EMAIL_PORT=465`,
`EMAIL_USE_SSL=true`, user = the full mailbox address. Do not repeat failed logins
many times: providers block accounts or IPs. Test email sending:

```bash
sudo -u checkermint-run /usr/local/lib/checkermint/manage.sh sendtestemail <address>
```

### Changing the settings

The settings in `/etc/checkermint/env` belong to the machine: the maintainer changes
them as `linard` (`sudoedit /etc/checkermint/env`), or a script does through `pam`
that holds no secret. Compose notices changed settings with the next deploy; at
once with `checkermint update`.

Upload limits: `UPLOAD_MAX_PHOTO_MB` and `UPLOAD_MAX_FILE_MB` (per file,
Django) and `UPLOAD_MAX_REQUEST_MB` (per request, Caddy;
`web` shows the value in help texts). All have
defaults (15, 20, 100); `python manage.py check` warns (`submissions.W001`)
if the request limit is smaller than a file limit. Too large requests get
a 413 with a short German message from Caddy.

### New secrets

`sudo /usr/local/lib/checkermint/renew-secrets.sh`, run by the maintainer in a
terminal (`ssh -t`), makes a new `SECRET_KEY` and a new database password on the
server itself and asks, without showing it, for the password of the mailbox, which
it tries at the mail server first (Enter keeps the present one). If the site does
not answer with the new secrets, the old ones come back. Everyone signs in again
afterwards. The `INTERNAL_TOKEN` of Forgejo is renewed too; its `SECRET_KEY` stays,
because data in its database is encrypted with it.

## 4. The site: updates and fixed commands

Updates of the site are **automatic** (ADR 0025): after a merge, CI pushes a new
image (`latest` and `sha-<commit>`), and within a minute the job `auto-update.sh
web sim` (section 6) notices it and runs `deploy.sh`. Nobody approves it. Check that
the site runs the new commit:

```bash
curl -s https://checkermint.ch/version   # {"commit": "<sha>", "short": "<sha7>"}
```

The commit is baked into the image by CI (`GIT_COMMIT` build arg →
`APP_COMMIT`); locally built images report `dev`.

`claude` runs these commands, exactly as they stand here, without any other
argument (`server/sudo/commands`):

| Command | What it does |
|---|---|
| `checkermint status` | one line of JSON: version, pinned build, running deploy or restore test, failed images, containers, installed state of `server/`, times and sizes of the dumps |
| `checkermint update` | the newest version now; also ends a rollback |
| `checkermint rollback` | the version that was live before; automatic updates of the site stop until `checkermint update` |
| `checkermint restore-test` | section 7 |
| `checkermint-git status`, `checkermint-git restore-test`, `checkermint-git logs` | Forgejo, section 10 |
| `checkermint logs web`, `checkermint logs caddy`, `checkermint logs sim`, `checkermint logs db` | the last 2000 lines |

`deploy.sh`, which all of them use:

1. remembers the image of every running container (local tags
   `checkermint-previous:web`, `…:caddy`, `…:db`, `…:sim`; list in `deploy-previous`),
2. pulls all images, runs migrations and starts the containers that changed; it
   never fetches anything for the machine,
3. checks the site through Caddy on the server itself: `/version` must report
   the commit of the new web image and the home page and the
   simulator must answer (up to 60 s),
4. on success notes the commit in `live` and removes old images; if a step after
   the pull fails (database start, migration, container start, site check) it
   **rolls back** (below).

A lock makes sure only one deploy runs at a time.

`auto-update.sh` decides like Compose whether an image is new: it compares
the container label `com.docker.compose.image` with
`docker image inspect --platform <os/arch> -f '{{.Id}}' <tag>`, i.e. the
manifest for the server's platform. It does not compare image IDs. With the
containerd image store (Docker 29) the ID is the digest of the
multi-platform index, and a registry can republish the index without
changing the image for this platform. Compose then keeps the container while
the IDs differ forever.

Log of the deploys, automatic ones (silent when nothing changed) and those of the
fixed commands:

```bash
journalctl -t checkermint-update --since "1 week ago"
```

### Automatic rollback and alert mail

If a deploy fails after the pull, `deploy.sh`:

- starts the remembered images again (exactly the state that ran before,
  not another commit) and checks the site again,
- writes the images that failed to `deploy-failed`; `auto-update.sh` does
  not retry them, the next new image from CI is deployed normally,
- mails `DEPLOY_ALERT_RECIPIENTS`, if the settings name any,
  (`manage.py notify_deploy`, sent from the running web container):
  - "Deploy fehlgeschlagen, alte Version wiederhergestellt": the old version
    runs again, the site is up;
  - "DRINGEND: Deploy fehlgeschlagen, Rollback hat nicht geklappt": the site
    is still down, act now (`checkermint status`, `checkermint logs web`);
  - "Deploy fehlgeschlagen: Image-Pull": nothing changed, `docker compose
    pull` failed; the mail contains the last lines of the error message.

  Network outages are mailed too. The same failure
  is mailed only once; a successful deploy clears `deploy-failed` and the
  mail marker `deploy-alert`. Not mailed: a failed pull in the check of
  `auto-update.sh` itself (`compose pull --quiet web sim`, every minute) is only
  logged (`auto-update: pull failed: …`), and the next run tries again.

Limits: migrations are not rolled back (the old code then runs against the
new schema; migrations should stay backwards compatible).

After an automatic rollback: fix the cause in a PR; its new image is deployed
automatically. To retry the same image, run `checkermint update` (it ignores
`deploy-failed`).

### Rollback by hand

`checkermint rollback` goes back to the version that was live before this one: it pins
the build `sha-<commit>` in the file `pin`, and automatic updates of the site stop
until `checkermint update` takes the pin away.

The **simulator** has its own image (ghcr.io/kreuzlin/checkermint-sim, a new one only
for merges that change `sim/`). The rollback by hand leaves it as it is: pin the old
commit in `sim/gears/UPSTREAM` in a PR (ADR 0020).

Migrations are **not** rolled back. The old code then runs against the newer
schema, which is fine for reading, but it can break writing: a column added
as `NOT NULL` without a database default makes the old code's inserts fail.
Example: rolling back to before #77 (`submissions/0003`, `via_phone`) would
break new uploads. Before rolling back across a migration:

1. List the migrations in between:
   `git diff --stat <old>..<new> -- '*/migrations/*'`.
2. Only data and nullable columns added → rollback is safe.
3. Otherwise prefer a fix forward (new PR), or restore the database dump
   taken before the deploy (section 7) and accept losing what happened
   since. The newest nightly dump is the one before; a fresh one before a risky
   migration is made through `pam run checkermint`
   (`runuser -u checkermint-run -- /usr/local/lib/checkermint/backup.sh`).

### Small dependency updates

Dependabot PRs that are *small updates* (CLAUDE.md, "Small dependency
updates": patch or minor versions of the same major, only the files that
belong to them, all checks green and not older than 24 hours) are merged
without asking, by the maintainer's automatic update job or by Claude; a new
version is proposed 3 days after its release (`cooldown` in
`.github/dependabot.yml`; security updates at once). Before the merge
`checkermint status` must show a newest backup of less than 24 hours, no running
deploy or restore test and no pinned build. The merge is installed automatically
as above; afterwards:

1. `/version` shows the merge commit;
2. the content of the site is there (the text the uptime check looks for);
3. the log of `web` since the deploy has no new error (`Traceback`,
   `ERROR`, `CRITICAL`, an answer 5xx).

If `deploy.sh` rolled back by itself, the update counts as failed. If check 2 or
3 fails, `checkermint rollback` starts the previous build. Either way the same version
is not installed again and no further update is merged until the cause is solved:
then fix forward or revert the update in a PR and run `checkermint update`.

An update that changes `server/` (an image in `server/app/compose.yaml`) is merged
the same way, but it is live only after a deploy of the machine (section 5); the
job asks for it.

**One-off steps after a deploy** (a command of `manage.py`, files for the media
volume) are listed in the PR and in `docs/STATUS.md`. `claude` has no command for
them: they run through `pam run checkermint` with the maintainer's approval, or by the
maintainer: `sudo -u checkermint-run /usr/local/lib/checkermint/manage.sh <command>`.

After a **GearsBot update PR** (ADR 0020) is live: if its report lists changed, added
or removed challenges, the import is run again that way, first with `--dry-run`:
`manage.sh import_gearsbot_challenges --dry-run`, then without (it writes). Published
versions are never changed; changed challenges get a new draft for the coaches
([`gearsbot-coaches.md`](gearsbot-coaches.md), section 4).

### Keeping images and the host up to date

- **App image**: built by CI from `main` with every merge, and again on Sundays with the
  newest Debian packages (ADR 0026).
- **Images of Caddy and the simulator**: built by `sim.yml` when `sim/` changes, and
  again on Sundays with the newest Alpine packages and the newest Go.
- **Caddy** (own image, above) and **`postgres:18`**: the daily run of `auto-update.sh`
  pulls them, so new builds of Caddy and PostgreSQL 18.x minor updates
  are applied automatically (PostgreSQL restarts for a few seconds).
- **Host**: section 6.
- **Dependabot PRs**: new minor/major versions arrive on Mondays; small updates
  are merged without asking (above). PostgreSQL major upgrades need a dump and
  restore (section 7) and are done deliberately.
- **Docker** itself is updated by `unattended-upgrades` too
  (`server/apt/53-docker-updates`); running containers restart with it.
- **Looks at the machine by itself**: `security-agent` (`server/security-agent/`,
  a copy of a shared source) lists once a week what is installed and lets Lynis
  look at the settings of Linux. `security-rights` compares every night what
  `claude` may do with `server/security-rights.toml` and signs the result with
  the host key of the server. Both only read and open no port; the maintainer's
  home network fetches the results with the fixed read commands `security-agent show`
  and `security-rights show`. Results and open points never go into this repository.
- A new right for `claude`, a new key or a new service account goes into
  `server/security-rights.toml` in the same change, and only when the maintainer
  has decided it; otherwise the nightly look reports it.

## 5. The machine: `pam deploy checkermint`

Everything in `server/` is installed by `server/setup.sh`, which runs as root and
only after the maintainer has approved it:

```bash
pam deploy checkermint --reason "what it is for and what it changes"   # main
pam deploy checkermint <commit> --reason "..."                         # another commit, e.g. back
```

- Merging such a change to `main` does not install it. `checkermint status` shows the
  installed state as `tree`; it must be the id of the folder on `main`:
  `git rev-parse origin/main:server`.
- `setup.sh` checks the Compose file and the Caddyfile before it changes anything,
  installs what differs, starts the containers that changed and checks the site.
  If the site does not answer, the files from before come back, and the deploy
  fails. A second run changes nothing.
- Single commands as root (packages, a look at a file): `pam run checkermint`.
- The way back: `pam deploy checkermint <commit before>`.
- Without `pam` the maintainer does the same as `linard` with `sudo`.

**Rehearsal**: `tools/rehearsal/` starts a throwaway server in a container, with
systemd and a Docker of its own; `setup.sh` there runs `server/` as it is in the
working copy and measures how long the site is away, `try.sh` checks what `claude`
may do and what not. Run it before every larger change of `server/`.

The files that are the same on every web server of the maintainer (`setup.sh`,
`access/`, `pam/`, the scripts in `app/`) are copies of a shared source and changed
there first; what belongs to this site is in `server/site.sh`, `app/compose.yaml`,
`app/Caddyfile`, `cron/`, `sudo/commands` and `ssh/01-only-these-users.conf`.

## 6. Scheduled jobs

`server/cron/checkermint`, installed as `/etc/cron.d/checkermint`, all as
`checkermint-run`. Times: Europe/Zurich, the time zone of the server.

| When | What | Log |
|---|---|---|
| every minute | `auto-update.sh web sim`: a new image of the site or the simulator | `journalctl -t checkermint-update` |
| 05:30 | `auto-update.sh`: all images, after a possible reboot | `journalctl -t checkermint-update` |
| 01:30 | `backup.sh` of Forgejo (section 10) | `journalctl -t checkermint-git-backup` |
| 02:00 | `backup.sh`: database and uploaded files, before the UpCloud backup at 02:15 (ADR 0008) | `journalctl -t checkermint-backup` |

After changing the time zone, `systemctl restart cron`.

**Automatic reboot** (section 1): `unattended-upgrades` runs once a day
(`apt-daily-upgrade.timer`, 06:00 plus up to 60 minutes). At the end of
each of its runs, also one that installed nothing, it looks for
`/var/run/reboot-required`; if the file exists, it schedules
`shutdown -r 05:00`, so the reboot happens at the next 05:00, usually the
following morning. That is after the Forgejo backup (01:30), the backup
(02:00) and the UpCloud backup. Docker starts all containers again
(`restart: unless-stopped`, Checkermint and Forgejo). Check the setting
with `apt-config dump | grep Automatic-Reboot`, a scheduled reboot with
`shutdown --show`.

## 7. Backups and restore

`backup.sh` (nightly, ADR 0017) writes to `/var/lib/checkermint/backups/`, readable for
the service account only; names, times and sizes are visible:

- `db-YYYY-MM-DD-HHMMSS.dump`: `pg_dump` custom format, the last 14 days.
- `media.tar`: copy of the uploaded files from the Docker volume `checkermint_media`
  (mounted only into `web`, private, ADR 0009); only the latest. Older states are in
  the UpCloud backups of the disk.

**Restore test** (changes nothing on the live site): `checkermint restore-test`.

It restores the newest dump into a throwaway PostgreSQL container (no network, at most
256 MB of memory) and extracts `media.tar` into a temporary directory, then compares
the rows of every table and the SHA-256 sum of every file with the running site.
`django_session` is left out: a visit can start a session. The container and the
temporary files are removed in every case. The last lines must read
`Restore matches the live database: yes` and `Media matches the live site: yes`
(exit code 0); differences are printed above them. Changes made since the backup show
up as differences.

**Restore for real** (overwrites the live data: stop and think first, make a fresh
backup of the current state if it is worth keeping), as the maintainer with
`sudo -u checkermint-run bash`:

```bash
. /usr/local/lib/checkermint/common.sh
# Database
compose exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' \
  < backups/db-YYYY-MM-DD-HHMMSS.dump
# Uploaded files: empty the volume, then unpack the copy
compose exec -T web sh -c 'find /app/media -mindepth 1 -delete'
compose exec -T web tar -C /app/media -xf - < backups/media.tar
```

From an UpCloud backup: restore the disk (whole server) in the control panel, or attach
the backup as an extra disk to a server and copy `/var/lib/checkermint/backups/` from it,
then restore as above.

## 8. Logs and status

`checkermint status`, `checkermint logs web` (Django and Gunicorn), `checkermint logs caddy`
(access log, TLS), `checkermint logs sim`, `checkermint logs db`; the jobs and the system: `journalctl`.

## 9. Domain switch and go-live

### Domain switch

Done for checkermint.ch on 2026-11-20 (first deploy). The site then runs
but is not productive yet; that is the checklist below.

1. DNS: point the main domain (and e.g. `www`) to the server; remove old
   `AAAA` records that point elsewhere. Do not touch mail records. If the
   domain is attached to an old web hosting, detach it there first, otherwise
   the provider may reset the records.
2. Wait until the authoritative name servers answer with the new IP (`dig`,
   see section 2).
3. The maintainer changes the settings (section 3) and applies them:

   ```
   SITE_ADDRESS=<domain>
   REDIRECT_ADDRESSES=www.<domain>
   ALLOWED_HOSTS=<domain>
   CSRF_TRUSTED_ORIGINS=https://<domain>
   ```

   ```bash
   checkermint update
   ```

4. Check: `https://<domain>/` (200, `X-Robots-Tag: noindex, nofollow` –
   the site is never indexed), `https://<domain>/media/…` is not served
   (404), redirects
   (301 to the main address), admin login, forms and email.
5. Record the deploy in `docs/STATUS.md`. Caddy sends HSTS for one year
   (without subdomains) – from now on the domain must stay on HTTPS.

### Go-live checklist

The app is **productive** once the maintainer says so: real participants
get accounts and their data must be kept. Before that, go through this
list (brief, sections 8.3 and 10, milestone 11). Items marked with the
issue are tracked there.

**Operations**

- [x] Server set up (section 1), domain switched, its checks
  (step 4 above) pass (2026-11-20).
- [ ] Email works (#3, #42): `sendtestemail` to an outside address
  arrives; a password reset email arrives and its link works; a
  notification about a submission reaches a coach. Not in spam.
  (2026-11-21: SPF, DKIM and DMARC pass, the external test email arrived
  in the inbox; the coach notification on a submission arrived in the
  inbox; the password reset works, its email landed in spam – accepted by
  the maintainer, common for reset emails. Still to try: the email to a
  participant after a review.)
- [x] Backups: nightly at 02:00, UpCloud backup after it (02:15); the restore
  test passes (#49, section 7).
- [x] Rollback tested (section 4, #50, 2026-11-20).
- [x] Container log retention matches the privacy page: 50 MB per
  container (`/etc/docker/daemon.json`, section 1; #97).
- [x] Disk: `df -h /` well below 80 % (25 % on 2026-11-21).

**Accounts and content** (in the admin, by the maintainer and coaches)

- [ ] Maintainer's superuser exists; coaches have staff accounts in the
  group "Coach" (no superusers).
- [ ] Topics, level table, first tasks with published versions and hints.
- [ ] GearsBot: simulator tried on the club's devices (3D performance;
  check "Funktionen 4", which logged a shader error in headless Chrome);
  the Basic Challenges reviewed by the coaches, hints added
  ([`gearsbot-coaches.md`](gearsbot-coaches.md)). All 61 imported and
  published on 2026-11-21 (maintainer's request).
- [ ] Badges attached to tasks (the eight badges with images exist since
  2026-11-21, #4, #120).
- [ ] No demo or test data on the server. Demo data was loaded for
  testing on 2026-11-20; remove it through `pam run checkermint` (one-off container, the
  site keeps `DEBUG=false`), as `checkermint-run` after `. /usr/local/lib/checkermint/common.sh`:
  `compose run --rm -e DEBUG=true web python manage.py seed_demo --remove`.
  If a real account has submitted to a demo task, the command refuses
  and removes nothing. Then check the admin lists.

**Pages and privacy**

- [ ] Landing page wording, privacy page and imprint reviewed; decision
  on a postal address in the imprint (2026-11-20: none, contact
  `privacy@checkermint.ch`).
- [x] Manual test of phone upload and live update
  ([`manual-testing.md`](manual-testing.md)) on the live site (2026-11-21,
  after fixing #128, #130, #132, #134).
- [ ] Public profile of a test participant shows nothing private (no real
  name, no email, no feedback).

**Switch to productive**

- [ ] `docs/STATUS.md`: the app is productive (date).
- [ ] Participants get their accounts.

## 10. Forgejo (git host)

The club's Forgejo (https://git.checkermint.ch, ADR 0023) runs as a Compose project of
its own on this server. Why it is set up the way it is, and how accounts are handled:
`kreuzlin/checkermint-git`, `docs/`. **What runs it is in `server/git/` here**, because
one deploy of the machine installs both (ADR 0025).

| Path | What |
|---|---|
| `/usr/local/lib/checkermint-git/` | Compose file and scripts (`server/git/`), owned by root |
| `/usr/local/bin/checkermint-git` | its fixed commands |
| `/etc/checkermint-git/env` | its two secrets |
| `/var/lib/checkermint-git/backups/` | its nightly backups, 14 days |

- `claude` runs `checkermint-git status` (image, state, backups), `checkermint-git logs`
  and `checkermint-git restore-test`. The test restores the newest backup into a
  throwaway Forgejo without a network and compares users and every branch and tag with
  the live one; the last line must be `Restore matches the live Forgejo: yes`.
  It starts with the settings of the live Forgejo, as a real restore does.
- **Caddy** reaches it through the Docker network `forgejo-proxy` (`172.30.0.0/24`, made
  by `setup.sh`); only `caddy` and `forgejo` are in it. If Forgejo is stopped,
  `git.checkermint.ch` answers `502`; Checkermint is not affected.
- **Check**: `curl -s -o /dev/null -D - https://git.checkermint.ch/` → `303` to `/user/login`
  with `X-Robots-Tag: noindex, nofollow`; `curl -s https://git.checkermint.ch/robots.txt`
  → `Disallow: /`; `http://` redirects to `https://`.

**Updates.** Dependabot proposes patch and minor versions of the LTS line for
`server/git/compose.yaml`. The image is part of the machine: after the merge it is
installed with `pam deploy checkermint`. `setup.sh` makes a backup right before, starts the
new image and waits up to 5 minutes until Forgejo is healthy and its sign-in page
answers. If not, it goes back by itself: the previous image **with that backup**, because
the Forgejo documentation does not promise that an older version runs on a database a
newer one has opened. The data of the failed version stays in a volume
`checkermint-git_forgejo_data_failed-<time>` (`kept` in `checkermint-git status`) until the
cause is known. Changed settings in the Compose file take the same way.

CI starts Forgejo with the real Compose file and Caddyfile before the merge and waits for
its healthcheck (`tools/forgejo/check.sh`, in the required job "Lint and test", when
`server/` changes); it also runs by hand on any machine with Docker.

**Language.** Everyone gets German. English has to stay in `FORGEJO__i18n__LANGS` as the
second language: without it Forgejo does not start as soon as a version brings a text that
is not translated yet (#187). Caddy therefore asks for German in the name of every browser.
Who picks English in the language menu of Forgejo still gets English.

**Accounts** are made by the maintainer, as `linard`, in a terminal; no command of
`claude` takes a name or a password:

```bash
sudo -u checkermint-run /usr/local/lib/checkermint-git/create-participant.sh <nickname>
sudo -u checkermint-run /usr/local/lib/checkermint-git/new-password.sh <nickname>
```

**Restore for real** (replaces the live data; stop and think first), as the maintainer
with `sudo -u checkermint-run bash`. `restore.sh` refuses a volume that is not empty:

```bash
. /usr/local/lib/checkermint-git/common.sh
compose down
docker volume rm "$VOLUME"
"$LIB/restore.sh" backups/forgejo-YYYY-MM-DD-HHMMSS.tar.gz "$VOLUME"
start
```

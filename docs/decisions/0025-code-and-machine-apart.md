# 0025: Code and machine apart

- Status: accepted (maintainer, 2027-01-01)
- Date: 2027-01-01
- After the model of kreuzlin/vrobot (ADR 0017 there)

## Context

Two kinds of changes reach the server: new versions of the site, and changes to
what runs it (Compose file, Caddyfile, scripts, jobs, SSH, packages, settings).
They need different care. A new version of the site is tested, runs in a container
and can be rolled back; it should go live without anyone waiting for it. Whoever
changes the other kind controls the whole server. Until now both came the same way:
a `git pull` in a checkout on the server and a script started by hand from outside.
The maintainer decided that Claude Code may do the first kind alone and the second
kind only with an approval for each change.

## Decision

- **The site comes as an image only.** The update job pulls the image that CI built
  from `main`, migrates, starts it and checks it. It fetches nothing else. There is
  no checkout of the repository on the server.
- **The machine comes from `server/`.** `server/setup.sh` installs it, as root, and
  runs only through `pam deploy checkermint`, which the maintainer approves each time. The
  installed files belong to root. The state can be compared: `checkermint status` names
  the Git id of the installed folder.
- **Forgejo comes the same way.** It shares the server and Caddy with Checkermint, so
  what runs it is in `server/git/` and one deploy installs both. A new image is part of
  the machine: `setup.sh` makes a backup first and goes back with it if Forgejo does not
  get healthy. Why Forgejo is set up as it is stays in `kreuzlin/checkermint-git`.
- **Accounts of participants are made by the maintainer only.** The scripts for them need
  an admin token and print a password; no fixed command of `claude` takes a free value.
- **A service account without a login** (`checkermint-run`) runs the jobs and talks to
  Docker. Nobody else is in the group `docker`, because that group means root.
- **Claude Code has an account without rights** (`claude`): it reads logs and runs
  the fixed commands of `checkermint` and `checkermint-git`, each allowed by itself and without free arguments.
  The settings and the backups are not readable for it; names, times and sizes of the
  backups are, for the monitoring.
- **The maintainer has an account of his own** (`linard`). Its key lies in the
  security chip of the Mac and needs a finger for every use; `sudo` therefore asks
  for no password. His key for new servers stays at the account `deploy` for now.
  Root logs in only with a certificate for a single approved command.
- **The containers get as few rights as possible:** not root, no capabilities
  (Caddy keeps the one for ports below 1024), `no-new-privileges`, a read-only image,
  no Docker socket, and of the server only the Caddyfile.

## Consequences

- A merge goes live within a minute after CI, without an approval and without anyone
  starting a deploy.
- Changes to `server/` take two steps: merge, then `pam deploy checkermint`. Until then
  the server runs the old files; `tree` in `checkermint status` shows it.
- A mistake in `server/` does not take the site down for long: the files are checked
  first, and if the site does not answer with them, the old ones come back.
- Rolling back is one fixed command (`checkermint rollback`) instead of a change of `.env`.
- The code that is merged runs with the settings of the site, and so can use them.
  What is merged to `main` therefore stays the decision that counts for the site.
- A new server needs the steps in `docs/deployment.md`, sections 1 to 3;
  `tools/rehearsal/` tries everything in a throwaway server first.

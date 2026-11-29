# 0023: Forgejo behind the Checkermint Caddy

- Status: accepted (maintainer, 2026-11-29)
- Date: 2026-11-29

## Context

The club runs a Git server (Forgejo) for children and coaches as a
workshop for code: examples, own programs, versions. Tasks, submissions and
reviews stay in Checkermint; nothing in Checkermint changes for Forgejo
(repository `kreuzlin/checkermint-git`, its ADR 0003). Forgejo runs on the
same server, which has room for it (check of 2026-11-29: about 1 GB of
memory available, 21 GB disk free). Ports 80 and 443 belong to Checkermint's
Caddy, which already manages the certificates.

## Decision

- Forgejo is a **separate Compose project** (`/srv/checkermint-git`), not a
  service of `compose.prod.yaml`. Its settings, backups and updates live in
  its own repository.
- Checkermint's Caddy gets a site block for **`{$GIT_ADDRESS}`**
  (`git.checkermint.ch` on the server; a harmless placeholder
  `http://git.localhost` when unset, like `SIM_ADDRESS`) that proxies to
  `forgejo:3000`. The block sets HSTS, `X-Robots-Tag: noindex, nofollow`, a
  Content Security Policy that allows only the own origin (plus `data:` and
  `blob:`, inline scripts and styles for Forgejo), serves `robots.txt`
  (`Disallow: /`) itself and limits a request to 100 MB (git push over
  HTTPS; Forgejo limits browser uploads per file).
- Only the **`caddy` service** joins the external Docker network
  **`forgejo-proxy`** (`172.30.0.0/24`, created once with
  `docker network create`). Forgejo cannot reach `web`, `db` or the volumes.
- **Checkermint has priority**: Forgejo has a hard memory limit of 512 MB;
  Checkermint's containers get none. Checkermint does not depend on Forgejo:
  Caddy resolves `forgejo` per request, so a stopped Forgejo only makes
  `GIT_ADDRESS` answer 502.
- DNS: the maintainer adds only the `git` record (A and AAAA), like `sim`
  (CLAUDE.md).

## Consequences

- The network `forgejo-proxy` must exist before `compose.prod.yaml` starts,
  also when Forgejo is not installed (docs/deployment.md, section 10);
  otherwise Caddy does not start.
- Changes to the block are Checkermint PRs that need the maintainer's OK
  (Caddy), and a deploy restarts Caddy briefly.
- Forgejo's data is in the UpCloud disk backups; its own nightly backup runs
  at 01:30, before Checkermint's (02:00) and UpCloud's (02:15).

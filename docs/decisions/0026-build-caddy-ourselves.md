# 0026: Build Caddy ourselves, and every image again once a week

- Status: accepted (maintainer, 2027-01-02)
- Date: 2027-01-02

## Context

The weekly Trivy scan (ADR 0024) was red from 2026-12-08 on (#170). Two causes:

- The official image `caddy:2.11` is rebuilt only with a release of Caddy. In
  between its Alpine packages and the program itself (Go and Go modules,
  compiled on the day of the release) stay as they are, whatever is fixed in
  the meantime. Waiting for a rebuild did not help within four weeks.
- Our own images get the security updates of their base system only when they
  are built. Without a merge, or without a change under `sim/`, they age too;
  and the layer with `apk upgrade` of the simulator came from the build cache.

An exception per finding would weaken the scan, and there would be new ones
every few weeks.

## Decision

- **Own Caddy image** `ghcr.io/kreuzlin/checkermint-caddy`: the same release of
  Caddy as in `caddy:2.11`, without plugins, compiled with `xcaddy` in
  `caddy:2.11-builder` (which has the current Go) on top of `caddy:2.11` with
  `apk upgrade`. Go modules that are newer than those of the release stand in
  the Dockerfile, each with its version; a line goes when the release has
  caught up.
- **One Dockerfile** for it and the simulator (`sim/gears/Dockerfile`, stages
  `caddy` and `sim`), because the simulator is the same Caddy with files.
  `sim.yml` builds, tries, scans and pushes both.
- **Every own image is built again on Sunday** (`ci.yml`, `sim.yml`), before
  the scan on Monday. The server takes the new images with its automatic
  updates as before, checks the site and goes back by itself if it fails.

## Consequences

- The exception for the Caddy program in `.trivyignore.yaml` is gone.
- A finding in a Go module that no release has fixed yet needs a new line in
  the Dockerfile; the scan says which module and version.
- Between releases we run a combination of Caddy and modules that upstream
  does not test. The smoke test, the check of the Caddyfile in CI and the site
  check on the server cover what we use of it.
- The way back: `image: caddy:2.11` in `server/app/compose.yaml`.

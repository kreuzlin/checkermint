# 0024: Scan images with Trivy

- Status: accepted (maintainer, 2026-12-08)
- Date: 2026-12-08
- 2027-01-02: Caddy is our own image, and every image is built again on Sunday, see [ADR 0026](0026-build-caddy-ourselves.md)

## Context

The production image is built in GitHub Actions (ADR 0006) from
`python:3.14-slim` plus the Python packages in `uv.lock`, and the simulator
image from a Caddy base (ADR 0019). Until now nothing checked these images
for known vulnerabilities, neither before a merge nor later, when a
vulnerability is published for a package that is already live. The
maintainer asked for Trivy in the pipeline (2026-12-08).

In March 2026 the Trivy GitHub Action itself was the target of a supply
chain attack: 76 of 77 tags of `aquasecurity/trivy-action` and all tags of
`aquasecurity/setup-trivy` were force-pushed to credential-stealing code,
and a malicious Trivy release was published (CVE-2026-33634,
GHSA-69fq-xp46-6x23). Workflows that referenced a tag ran the attacker's
code; workflows pinned to a safe commit SHA did not.

## Decision

- **Pull requests:** the job "Build image (linux/amd64)" loads the image
  it builds and scans it with Trivy. It fails on **HIGH or CRITICAL**
  vulnerabilities **that have a fix** (`ignore-unfixed`) and on **secrets**
  found in the image. Because the job is already a required check and the
  branch must be up to date with `main`, nothing with such a finding is
  merged, and no ruleset change is needed.
- **Simulator image:** `sim.yml` runs the same gate before it pushes
  (since #168).
- **Weekly:** `.github/workflows/trivy.yml` scans the `latest` app and
  simulator images in GHCR and the public `caddy` image of
  `compose.prod.yaml`, which terminates TLS for every site (since #168) (Mondays 05:17 UTC, also runnable by hand). A
  failed run notifies the maintainer; the fix is a rebuild with updated
  packages, usually a PR that bumps a dependency or simply rebuilds on a
  newer base image.
- **Pinning:** `aquasecurity/trivy-action` is referenced by its full commit
  SHA (`ed142fd…`, release v0.36.0, which itself pins `setup-trivy` by SHA),
  and the Trivy binary version is set explicitly (`v0.70.0`). Tags are never
  used for these two. Updates are deliberate PRs that check the new release
  first.
- **Keep the image clean** so the gate rarely blocks: the Dockerfile
  installs the Debian security updates on top of `python:3.14-slim` (the
  official image often lags behind Debian), in a layer that CI rebuilds once
  a day (build argument `OS_UPDATES_DATE`), and removes `pip`, which the
  app does not use (it installs with uv) and whose vendored libraries
  (urllib3, msgpack, setuptools' `pkg_resources`) were the only Python
  findings of the first scan. The CI workflow can be run by hand on `main`
  (`workflow_dispatch`) to rebuild and push the image without a code change,
  e.g. after the weekly scan found fixed packages; then deploy as usual.
- **Exceptions** go into `.trivyignore.yaml`, one entry per finding with a
  reason (`statement`) and an expiry date (`expired_at`). An exception
  weakens a required check, so it needs the maintainer's OK (CLAUDE.md).
- MEDIUM and LOW findings, unfixed vulnerabilities and misconfiguration
  checks are not part of the gate: they would block merges without anything
  we could change.

## Consequences

- A vulnerable dependency or base image can no longer be merged unnoticed,
  and live images are checked again every week.
- The image job takes a little longer on pull requests (Trivy database
  download, cached per day, plus the scan), and the first build of a day
  also installs the OS updates and the Python dependencies again; it still
  runs in parallel with the tests.
- A newly published vulnerability in the base image can block all pull
  requests until a fixed package is available or an exception is agreed.
  `ignore-unfixed` keeps this rare: a finding only blocks once a fix exists,
  and then a rebuild usually picks it up.
- The first weekly run found the simulator image and the main Caddy on
  `caddy:2.10` (Caddy 2.10.2) with many fixable findings, among them
  CRITICAL ones in the Caddy binary. Both moved to `caddy:2.11` (#168); a
  CI job validates `deploy/Caddyfile` with the Caddy version of
  `compose.prod.yaml`, so such an upgrade is checked before it lands.

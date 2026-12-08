# 0024: Scan images with Trivy

- Status: accepted (maintainer, 2026-12-08)
- Date: 2026-12-08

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
- **Weekly:** `.github/workflows/trivy.yml` scans the `latest` app and
  simulator images in GHCR (Mondays 05:17 UTC, also runnable by hand). A
  failed run notifies the maintainer; the fix is a rebuild with updated
  packages, usually a PR that bumps a dependency or simply rebuilds on a
  newer base image.
- **Pinning:** `aquasecurity/trivy-action` is referenced by its full commit
  SHA (`ed142fd…`, release v0.36.0, which itself pins `setup-trivy` by SHA),
  and the Trivy binary version is set explicitly (`v0.70.0`). Tags are never
  used for these two. Updates are deliberate PRs that check the new release
  first.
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
  download, cached per day, plus the scan); it still runs in parallel with
  the tests.
- A newly published vulnerability in the base image can block all pull
  requests until a fixed package is available or an exception is agreed.
  `ignore-unfixed` keeps this rare: a finding only blocks once a fix exists,
  and then a rebuild usually picks it up.
- The simulator image is only scanned weekly, not on its pull requests.

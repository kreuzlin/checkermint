# CLAUDE.md

Guidelines for working on this repository (Checkermint, https://checkermint.ch).
Applies to Claude Code and human contributors.

## Session start

Every new session first works out the current state itself – the
conversation history of earlier sessions is not available. Run `/start`
(`.claude/commands/start.md`) or do the same by hand:

1. `git status --short` (uncommitted changes? ask before switching), then
   `git switch main && git pull`.
2. Read `docs/STATUS.md` – current state, infrastructure, open issues, next
   steps.
3. `git log --oneline -15`
4. `gh pr list --state open`
5. `gh issue list --state open`
6. `gh run list --limit 10` (failed or cancelled runs on `main`?)
7. Live version: `curl -s https://checkermint.ch/version` and compare with
   `git rev-parse origin/main`.

Report the result to the maintainer in German before starting new work.

## Project context

- Checkermint is the training platform of the VRoboT robotics club: coaches
  publish tasks, participants (children aged 7 to 16) submit solutions,
  coaches review them with stars and feedback, participants collect points,
  levels per topic and badges.
- **Requirements: [`docs/PROJECT_BRIEF.md`](docs/PROJECT_BRIEF.md)** – roles,
  privacy principles, functional scope of version 1, milestones. Read the
  relevant section before working on a feature.
- **GearsBot simulator: [`docs/GEARSBOT_BRIEF.md`](docs/GEARSBOT_BRIEF.md)**
  – approved by the maintainer (2026-11-21), goes beyond version 1:
  self-hosted GearsBot, tasks linked to simulator worlds, import of the
  Basic Challenges. Spike results in `docs/gearsbot-spike.md`, decisions in
  ADRs 0019–0022. Its section 4 lists what stays out of scope.
- Live on https://checkermint.ch (server details in `docs/STATUS.md`). DNS
  changes are done by the maintainer; only the apex and `www` records of
  checkermint.ch are ever changed, plus the new `sim` record for the
  simulator (GearsBot brief) and the new `git` record for the club's
  Forgejo (repository `kreuzlin/checkermint-git`, maintainer's decision
  2026-11-29). `sim` and `git` are only added, never another record.
- Tasks, topics, hints, badges and accounts are maintained by coaches through
  the Django admin – the admin must be understandable for non-technical users
  (German `verbose_name`s, help texts, sensible list views and filters).
- Scope of version 1: brief, section 5 (out of scope: section 6). Beyond
  that only the GearsBot brief (section 3). No other features without
  asking.

## Privacy (binding)

The privacy principles in the brief (section 4) are hard rules. In short:

- Uploads (photos, files) are never public: stored outside the static/public
  path and served only through an authenticated Django view, never by Caddy.
- EXIF metadata (incl. GPS) is stripped from every uploaded image.
- Real names and email addresses never appear on public pages; public
  profiles show only what the participant has made public.
- Nothing is indexed: `robots.txt` disallows everything, every response sends
  `X-Robots-Tag: noindex, nofollow`, no sitemap.
- No third-party requests: no external fonts, avatar APIs, trackers or
  analytics.

## Stack (binding)

- Django 5.2 LTS with Django templates. No React/SPA, no frontend build step
  unless it becomes necessary.
- Python dependencies only via **uv** (`pyproject.toml`, `uv.lock`).
  No `pip install`, no `requirements.txt`.
- **Ruff** for linting and formatting.
- **PostgreSQL** – also locally, no SQLite.
- **Docker Compose** for development and production.
- Production: UpCloud, Ubuntu 26.04 LTS, Caddy (automatic HTTPS).
- GitHub Actions builds images for `linux/amd64` (development happens on
  Apple Silicon, the server is x86).

Rationale lives in `docs/decisions/`. To deviate, write a new ADR first.

## Language

| What                                                        | Language |
|-------------------------------------------------------------|----------|
| Conversation with the maintainer                            | German   |
| Website content, templates (user-facing text), admin labels, form and error messages | German (Swiss spelling: «ss», never «ß») |
| Documentation (README, CLAUDE.md, docs/, ADRs)              | English  |
| Code: identifiers, comments, docstrings, commit messages    | English  |

- `LANGUAGE_CODE = "de-ch"`, `TIME_ZONE = "Europe/Zurich"`, `USE_TZ = True`.

## Workflow

- **Pull requests.** The default branch is `main`. Never commit or push
  directly to `main`.
  - Each step gets its own branch from an up-to-date `main`, named
    `<type>/<short-description>` (e.g. `feat/events`, `fix/contact-form`,
    `docs/…`, `chore/…`). **Never stack PRs** (maintainer's rule,
    2026-11-21): every PR starts from `main`, one after another; a PR that
    depends on another one waits until that one is merged.
  - Push the branch and open a PR against `main` with `gh pr create`; the PR
    description (English) explains what changed and how it was tested.
  - `main` is protected by the ruleset "protect main" that only allows
    **squash merges**. The PR title becomes the commit message on `main`, so
    write it as a good commit subject (English, imperative, e.g. "Add events
    calendar").
  - The ruleset also requires the CI checks "Lint and test" and
    "Build image (linux/amd64)" to pass before a PR can be merged, and the
    branch to be **up to date with `main`** ("Require branches to be up to
    date before merging"): CI tests only pull requests, not `main` again
    (#119), so the tested merge result must be what lands on `main`. If a
    job is renamed in `.github/workflows/ci.yml`, update the ruleset as
    well.
  - Repository settings: **auto-merge is allowed** and **head branches are
    deleted automatically** after the merge.
- **Merging – Claude merges every PR itself** once the checks are green
  (maintainer's rule, 2026-11-21; the maintainer no longer merges on
  GitHub):
  1. `gh pr merge <N> --squash --auto`. With green checks GitHub merges
     right away; otherwise the PR is queued and merges once the checks pass.
  2. Check the result with
     `gh pr view <N> --json state,mergedAt,autoMergeRequest`: `state` is
     `MERGED`, or `autoMergeRequest` is set (queued – wait with
     `gh pr checks <N> --watch`, then check again). If the PR stays queued
     because `main` moved in the meantime (`mergeStateStatus` `BEHIND`),
     run `gh pr update-branch <N>`; the checks run again and auto-merge
     continues. Anything else means the merge did not happen – report it.
  3. Check that it went live (see "Deploys are automatic") and report.
  - Ask the maintainer once, early, only for what nobody has decided yet and what
    is irreversible or a matter of trust: deleting data (also migrations that
    delete or rework it), costs, messages to third parties, new rights, changes that weaken a control, check, alert or backup
    (e.g. a test or scan step, a new entry in `.trivyignore.yaml`).
  - If the PR is already merged, say so and skip the merge command.
- **Small dependency updates – merged without asking** (maintainer's
  decision, 2026-12-30). A Dependabot PR is a *small update* when all of
  these hold:
  - opened by Dependabot and changed by no one else (every commit by
    `dependabot[bot]`);
  - only patch or minor versions within the same major version; Django only
    within 5.2, no new Python minor version, no new PostgreSQL major version;
  - only the files that belong to the update: `pyproject.toml` and
    `uv.lock`, the `FROM` lines of the Dockerfiles, the `image:` lines of the
    compose files, the version of an action (`uses:`) in the workflows;
  - no migration, no new entry in `.trivyignore.yaml`, no other change to
    scripts or workflows, no secrets;
  - all checks green, not older than 24 hours, on the current `main`.

  A small update is merged (squash) without asking – by the maintainer's
  automatic update job or by Claude – and installed the normal way
  (automatically within a minute after CI has pushed the image, see
  "Deploys are automatic" below), only when the newest backup is less than 24 hours old and no
  deploy or restore test is running. Afterwards the version (`/version`
  shows the merge commit), the content of the site and the log (no new
  errors) are checked. If a check fails, the previous version is started
  again (`checkermint rollback`; automatic deploys stop until `checkermint update`, once the
  cause is solved), the same version is not tried again and no further update
  is installed until the cause is solved. Dependabot PRs do not update
  `docs/STATUS.md`. Everything else – a new major version, red checks, any
  other change – is no small update and goes the normal way ("Merging"). An update
  of an image in `server/` is live only after `pam deploy checkermint`.
- **Deploys are automatic** (ADR 0025): within about a minute after CI has pushed
  the image for a merge commit, the server starts it. After a merge, check
  `https://checkermint.ch/version`; if it still shows the old commit after
  5 minutes, look at `checkermint status` and the log
  (`journalctl -t checkermint-update`) and run `checkermint update`.
- **Trivy findings** (ADR 0024): if the image scan fails, first try to fix
  it (update the dependency in `uv.lock`, or rebuild on a newer base
  image). Only if no fix is possible, propose an entry in
  `.trivyignore.yaml` with reason and expiry date and ask for the OK.
  `aquasecurity/trivy-action` stays pinned to a full commit SHA, never a
  tag.
- **Do not pipe `gh` or `git` output** through `tail`, `head`, `grep` or
  similar, and do not hide their stderr: errors and hints must stay
  visible.
- **Small steps.** Commit after every working step (tests green, Ruff clean).
  Keep PRs small – one step of the plan per PR. Keep migrations in their own
  PR where possible, so the rest can be merged without waiting.
- Before committing: `uv run ruff check . && uv run ruff format --check .` and
  `docker compose exec web python manage.py test`.
- Tests cover the most important behaviour (e.g. visibility rules, forms incl.
  spam protection, page titles and meta descriptions).
- Keep docs in sync: model changes → `docs/data-model.md`, architecture or
  operations changes → `docs/architecture.md` / `docs/deployment.md`,
  fundamental decisions → new ADR in `docs/decisions/`.
- **Every PR updates `docs/STATUS.md`** (Dependabot PRs excepted): at least "Last updated", plus what
  the PR changes (state, open issues, next steps). Work done directly on the
  server (content, `.env`, deploys) is recorded there too, in the next PR.
- Open work is tracked as GitHub issues (labels `ops`, `content`, `bug`,
  `enhancement`); reference them in PRs (`Fixes #N`).

## Code and machine (ADR 0025)

- **Without approval:** the site. Merging to `main` deploys it; on the server
  (`ssh checkermint`, user `claude`) the fixed commands `checkermint status`, `update`,
  `rollback`, `restore-test` and `logs web|caddy|sim|db`, and
  `checkermint-git status`, `restore-test` and `logs`, and reading `journalctl`.
- **With the maintainer's approval, each time:** the machine. Everything in
  `server/` (Compose file, Caddyfile, scripts, jobs, SSH, accounts) comes to the
  server only with `pam deploy checkermint --reason "..."` after the merge; packages,
  settings and anything else as root with `pam run checkermint`. Never by hand.
- A PR that changes `server/` is rehearsed first (`tools/rehearsal/`) and names the
  way back. After the deploy, `tree` in `checkermint status` must be
  `git rev-parse origin/main:server`.
- Claude never uses the accounts `linard`, `deploy` and `checkermint-run` and never reads
  `/etc/checkermint/env`, `/etc/checkermint-git/env`, a backup or an uploaded file, not
  even through an approved script. Giving `claude` another command, a group, `sudo` or a container more rights is a new right: only
  with the maintainer's yes.
- If something goes wrong: first get the site back (`checkermint rollback`, or
  `pam deploy checkermint <commit before>`), then look for the cause.
- **Forgejo** (repository `kreuzlin/checkermint-git`) runs on the same server; what runs
  it is in `server/git/`, and its image comes only with a deploy of the machine.
- **This repository is public.** No weaknesses, no addresses of private networks, no
  reports and nothing about other machines of the maintainer in files, commits, PRs
  and issues.

## Secrets

- Secrets only in `.env`, on the server in `/etc/checkermint/env` (never committed). The repo contains only
  `.env.example` with placeholders and comments.
- Every new environment variable is documented in `.env.example` at the same time.
- No passwords, tokens or personal data in code, tests, fixtures or docs.
- Secrets are entered on the server by the maintainer, never passed through
  chat, issues or the repo.

## Conventions

- Small, topic-focused Django apps (e.g. `posts`, `events`, `contact`).
- Every public page sets `<title>` and `<meta name="description">`: views use
  `core.seo.SeoMixin` (`page_title`, `meta_description`); the base template
  renders title and description, falling back to `SITE_TITLE` /
  `SITE_DESCRIPTION` from settings. No canonical, Open Graph or sitemap:
  nothing is indexed (`core.middleware.NoIndexMiddleware`, `/robots.txt`,
  `<meta name="robots">`).
- Templates extend `base.html`. New sections get a main navigation entry in
  `core/navigation.py`.
- Styles live in `core/static/core/css/site.css` (plain CSS, no framework),
  colours as CSS variables on `:root`. Accent colours are for accents only;
  text must meet contrast requirements (use `--text-muted` for secondary
  text). Errors must not rely on colour alone.
- Logo and image originals live in `design/` (not served, not in the image);
  web assets are generated from them by a script, not edited by hand. Only
  use images whose usage rights are clear.
- Rich text (task instructions, feedback, "about me") is Markdown, rendered
  only with the `|markdown` filter (`core.markdown`: allow-list sanitising
  with nh3, no images or raw HTML). Never render user content with `|safe`.
- Images always have an alt text field; it is required when an image is set.
  Exception: participants' submission photos get a generated alt text
  (ADR 0014).
- Coaches are staff users in the group "Coach" (never superusers);
  participants are plain users without staff status. A new content model
  gets its permissions for the coach group via a data migration.
- Uploaded files (photos, files) live under `MEDIA_ROOT` on a Docker volume
  and are private (see "Privacy"); static files are collected during the
  image build.
- Time logic (e.g. "past events") uses `django.utils.timezone.now()`, never
  naive datetimes.

## Useful commands

```bash
docker compose up --build                            # dev environment
docker compose exec web python manage.py <command>   # manage.py inside Docker
docker compose exec web python manage.py test
uv run ruff check . --fix
uv run ruff format .
```

- Inside the container use `python manage.py`, not `uv run` (the venv is
  at `/opt/venv` and on `PATH`; `uv run` would try to sync dev dependencies).
- `compose.yaml` is the development setup; `server/app/compose.yaml` is production
  (Caddy + GHCR image, see `docs/deployment.md`).

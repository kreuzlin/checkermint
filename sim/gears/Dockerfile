# GearsBot simulator image (ADR 0019, 0020). Build context: sim/gears.
# Built for linux/amd64 by GitHub Actions (.github/workflows/sim.yml).
#
# Two images come from here: `caddy`, the main Caddy of the server (ADR 0026),
# and `sim`, the same Caddy with the GearsBot files on port 8080 (plain HTTP,
# Docker network only). The stage `build` fetches upstream GearsBot at the
# commit pinned in UPSTREAM and assembles the site with build.py.

FROM python:3.14-slim AS build

RUN apt-get update \
    && apt-get install -y --no-install-recommends git ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
COPY UPSTREAM ./

# Fetch exactly the pinned commit; build.py checks that HEAD matches it.
RUN git init -q upstream \
    && git -C upstream fetch -q --depth 1 https://github.com/QuirkyCort/gears.git "$(cat UPSTREAM)" \
    && git -C upstream checkout -q FETCH_HEAD

COPY . ./sim
RUN python -I sim/build.py upstream sim /site

# Caddy, compiled here (ADR 0026): the official image is rebuilt only with a
# release of Caddy, so its program keeps an old Go and old Go modules for
# months. The builder image brings the current Go; the modules below are newer
# than the ones of the release. Remove a line once the release has that version
# or a newer one (`caddy build-info`).
FROM caddy:2.11-builder AS caddy-build

ARG OS_UPDATES_DATE=local
RUN echo "Build: ${OS_UPDATES_DATE}" \
    && xcaddy build "${CADDY_VERSION}" --output /caddy \
        --replace golang.org/x/net=golang.org/x/net@v0.64.0 \
        --replace github.com/klauspost/compress=github.com/klauspost/compress@v1.20.2

# The main Caddy of the server (server/app/compose.yaml) and the base of the
# simulator. apk upgrade adds the Alpine security updates the base image does
# not have yet (ADR 0024); CI passes the current date, so it runs every day.
FROM caddy:2.11 AS caddy

ARG OS_UPDATES_DATE=local
COPY --from=caddy-build /caddy /usr/bin/caddy
# The capability of the official image, which COPY does not keep.
RUN echo "OS updates: ${OS_UPDATES_DATE}" \
    && apk upgrade --no-cache \
    && setcap cap_net_bind_service=+ep /usr/bin/caddy \
    && caddy version

FROM caddy AS sim

COPY Caddyfile /etc/caddy/Caddyfile
COPY --from=build /site/version.caddy /etc/caddy/version.caddy
COPY --from=build /site /srv

EXPOSE 8080

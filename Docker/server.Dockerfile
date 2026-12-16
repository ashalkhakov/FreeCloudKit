# fcl-serve in an image of its own: the server, the admin app it serves to a
# browser (Apps/AdminWeb), fcltool beside it (which deploys an app's model
# to it) and momc (the model compiler, for an app's .xcdatamodeld), and the
# shared libraries they run on, nothing else (no shell, no package manager). As LogBook's server
# image is, built on the releases .github/pins.env names, as CI builds: the
# GNUstep stack, FreeCoreData with its PostgreSQL and MySQL stores,
# GCDWebServer and ODataKit, each an archive unpacked at /
# (gnustep-release-actions' docker.yml passes their versions as build
# arguments of the same names; built by hand, pins.env's are taken); the
# library and the server from here.
#
#   docker build -f Docker/server.Dockerfile -t freecloudkit-server .
#   docker run -p 8080:8080 -v fcl:/data freecloudkit-server
#
# It starts with no app's model: each app's is deployed to a container of
# its own, in the admin app (http://<where it runs>:8080/), by fcltool or
# from the app. A model given with FCL_MODEL is the one app's a server of
# one app has.
#
#   docker run --rm -v "$PWD":/work --user "$(id -u)" --entrypoint /app/momc \
#     freecloudkit-server /work/Notes.xcdatamodeld /work/Notes.momd
#
# Its settings are environment variables, FCL_ and the setting's name
# (docs/server.md): FCL_SERVICE_ROOT, FCL_JWT_ISSUER, FCL_STORE_KIND, ...
#
# Not Alpine: GNUstep's runtime (libobjc2, libdispatch, gnustep-base) is
# built and tested on glibc. The final stage is FROM scratch: the libraries
# are glibc's and the stack's, copied from where they were built.

ARG UBUNTU=22.04

FROM ubuntu:${UBUNTU} AS libraries
ARG DEBIAN_FRONTEND=noninteractive
ARG GNUSTEP_PATCHES_VERSION
ARG FREECOREDATA_VERSION
ARG GCDWEBSERVER_VERSION
ARG ODATAKIT_VERSION
# Through caching proxies that answer with stale indexes: no pipelining, no
# proxy caches, retries (as ODataKit's images).
RUN printf 'Acquire::http::No-Cache "true";\nAcquire::BrokenProxy "true";\nAcquire::http::Pipeline-Depth "0";\nAcquire::Retries "3";\n' \
      > /etc/apt/apt.conf.d/99-freecloudkit
COPY .github/pins.env /tmp/pins.env
# The archives, the stack first; then the packages building on the stack
# needs (its own list, beside it), and the server's: FreeCoreData's SQLite,
# PostgreSQL and MySQL clients, and GnuTLS (push messages).
RUN set -e; \
    apt-get update; apt-get install -y --no-install-recommends ca-certificates curl xz-utils; \
    for name in GNUSTEP_PATCHES FREECOREDATA GCDWEBSERVER ODATAKIT; do \
      eval "version=\${${name}_VERSION:-}"; \
      [ -n "$version" ] || version=$(sed -n "s/^${name}_VERSION=//p" /tmp/pins.env); \
      repo=$(echo "$name" | tr 'A-Z_' 'a-z-'); \
      parts=$(sed -n "s/^${name}_PARTS=\"*\([^\"]*\)\"*$/\1/p" /tmp/pins.env); \
      for archive in "$repo" $(for part in $parts; do echo "$repo-$part"; done); do \
        curl -fsSL -o /tmp/archive.tar.xz "https://github.com/ashalkhakov/$repo/releases/download/v$version/$archive-$version-ubuntu22.04-$(uname -m).tar.xz"; \
        tar -C / -xJf /tmp/archive.tar.xz; rm /tmp/archive.tar.xz; \
      done; \
    done; \
    grep -v '^#' /opt/gnustep/share/gnustep-patches/packages-ubuntu.txt \
      | xargs apt-get install -y --no-install-recommends libsqlite3-dev libpq-dev libmariadb-dev libgnutls28-dev tzdata; \
    update-alternatives --install /usr/bin/ld ld /usr/bin/ld.gold 10; \
    rm -rf /var/lib/apt/lists/*
ENV CC=clang CXX=clang++ LIBRARY_COMBO=ng-gnu-gnu RUNTIME_VERSION=gnustep-2.0

# The admin app for a browser: Cappuccino's, built by node
# (Apps/AdminWeb/fetch.sh gets what it is built on, at the commits
# Apps/AdminWeb/pins.env names). The same files on every processor.
FROM --platform=$BUILDPLATFORM node:22-bookworm-slim AS console
RUN set -e; apt-get update; apt-get install -y --no-install-recommends ca-certificates git; rm -rf /var/lib/apt/lists/*
WORKDIR /usr/src/freecloudkit
COPY Apps/AdminWeb/fetch.sh Apps/AdminWeb/pins.env Apps/AdminWeb/
RUN Apps/AdminWeb/fetch.sh /cappuccino
COPY Apps/AdminWeb Apps/AdminWeb
RUN FREECOREDATA_CAPPUCCINO=/cappuccino/FreeCoreData-Cappuccino ODATAKIT_CAPPUCCINO=/cappuccino/ODataKit-Cappuccino \
    Apps/AdminWeb/build.sh /console

# The library and the server alone (FCL_SERVER_ONLY: no examples, no app).
FROM libraries AS build
ARG VERSION=0.0.0
COPY . /usr/src/freecloudkit
WORKDIR /usr/src/freecloudkit
RUN set -e; . /opt/gnustep/System/Library/Makefiles/GNUstep.sh; export LD_LIBRARY_PATH=/opt/gnustep/lib:$LD_LIBRARY_PATH; \
    make FCL_SERVER_ONLY=yes; make install FCL_SERVER_ONLY=yes

# What the server needs at run time, at the paths it was built with
# (Docker/collect-server.sh), into /rootfs.
FROM build AS collect
RUN Docker/collect-server.sh /rootfs

FROM scratch AS server
COPY --from=collect /rootfs /
COPY --from=console /console /app/console
ENV LD_LIBRARY_PATH=/opt/gnustep/lib:/opt/gnustep/Local/Library/Libraries:/opt/gnustep/System/Library/Libraries \
    HOME=/data TZ=UTC \
    FCL_PORT=8080 FCL_LOCALHOST=NO \
    FCL_STORE_URL=/data \
    CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
USER 10001:10001
WORKDIR /data
VOLUME /data
EXPOSE 8080
ENTRYPOINT ["/app/fcl-serve"]

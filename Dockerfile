# syntax=docker/dockerfile:1.29@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# Garage: the Garage S3 object store and the garage-webui admin panel in one
# container.
#
# Both upstream projects publish `scratch`-based images with a single static
# binary each, pulled in with multi-stage COPY --from, so nothing is rebuilt
# from source. s6-overlay supervises both processes.
#
# GitHub:  https://github.com/junkerderprovinz/garage
# Image:   ghcr.io/junkerderprovinz/garage
# License: AGPL-3.0-only

ARG GARAGE_VERSION=v2.6.0@sha256:4b5a318fc9fe2fbec5d3af590eeafe05d83492e6411266fa0b9e215c20264013
ARG WEBUI_VERSION=latest@sha256:17c793551873155065bf9a022dabcde874de808a1f26e648d4b82e168806439c
# renovate: datasource=github-releases depName=just-containers/s6-overlay versioning=loose
ARG S6_OVERLAY_VERSION=3.2.3.2

# The official Garage binary (Deuxfleurs, Rust, scratch-based).
ARG GARAGE_VERSION
FROM dxflrs/garage:${GARAGE_VERSION} AS garage

# The official garage-webui binary (khairul169, Go, scratch-based).
ARG WEBUI_VERSION
FROM khairul169/garage-webui:${WEBUI_VERSION} AS webui

FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c

ARG S6_OVERLAY_VERSION
ARG TARGETARCH
ARG GARAGE_VERSION

LABEL org.opencontainers.image.title="Garage" \
      org.opencontainers.image.description="Garage's S3-compatible object store and its web admin panel, bundled into one container" \
      org.opencontainers.image.source="https://github.com/junkerderprovinz/garage" \
      org.opencontainers.image.licenses="AGPL-3.0-only" \
      org.opencontainers.image.version="${GARAGE_VERSION}" \
      org.opencontainers.image.vendor="junkerderprovinz" \
      maintainer="junkerderprovinz"

# hadolint ignore=DL3002
USER root
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# - gosu:        minimal setuid helper for the s6 service scripts
# - openssl:     generate rpc_secret / admin_token when not supplied
# - ca-certificates, curl: health checks
# - tzdata:      TZ env var support
# - xz-utils:    decompress s6-overlay .tar.xz archives
# The upgrade takes the security fixes published since the base image was built.
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
    && apt-get install -y --no-install-recommends \
        gosu \
        openssl \
        ca-certificates \
        curl \
        tzdata \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

# s6-overlay v3, the init system and process supervisor.
RUN case "${TARGETARCH}" in \
        amd64)  S6_ARCH="x86_64"   ;; \
        arm64)  S6_ARCH="aarch64"  ;; \
        arm)    S6_ARCH="arm"      ;; \
        *)      echo "Unsupported arch: ${TARGETARCH}" && exit 1 ;; \
    esac \
    && S6_BASE="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}" \
    && curl -fsSL "${S6_BASE}/s6-overlay-noarch.tar.xz"     | tar -C / -Jxp \
    && curl -fsSL "${S6_BASE}/s6-overlay-${S6_ARCH}.tar.xz" | tar -C / -Jxp

# The two static binaries. garage-webui's image entrypoint is /bin/main;
# garage's is /garage.
COPY --from=garage /garage       /usr/local/bin/garage
COPY --from=webui  /bin/main     /usr/local/bin/garage-webui

RUN chmod +x /usr/local/bin/garage /usr/local/bin/garage-webui \
    && /usr/local/bin/garage --version \
    && mkdir -p /data /config

# The shared init-log banner from .github/assets/banner-raw.txt, with CRs
# stripped so the log shows it cleanly. print-banner.sh prints it from the
# garage-ready service as the last log block.
COPY .github/assets/banner-raw.txt /usr/local/share/banner-raw.txt
RUN tr -d '\r' < /usr/local/share/banner-raw.txt > /usr/local/share/banner.txt

COPY rootfs/ /
RUN chmod +x /usr/local/bin/print-banner.sh \
    /etc/cont-init.d/10-config.sh \
    /etc/services.d/garage/run \
    /etc/services.d/garage-webui/run \
    /etc/services.d/garage-ready/run

# S3 API (3900), S3 website (3902), WebUI (3909). RPC (3901) and the admin
# API (3903) are internal-only (webui talks to it over localhost) and not
# published by the Unraid template.
EXPOSE 3900 3902 3909

VOLUME ["/data", "/config"]

ENTRYPOINT ["/init"]

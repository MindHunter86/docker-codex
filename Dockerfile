# syntax=docker/dockerfile:1
ARG BUILDER_IMAGE=debian:13-slim
ARG RUNTIME_IMAGE=gcr.io/distroless/static-debian13:nonroot

### codex download
FROM --platform=$BUILDPLATFORM ${BUILDER_IMAGE} AS build
LABEL maintainer="mindhunter86 <mindhunter86@vkom.cc>"

ARG TARGETARCH
ARG CODEX_VERSION=0.172.0
ARG CODEX_SHA256=a2342a8f7f68f088be30620ccfe9cb84162c93a6b56177855961cda3ed6be392

USER 0:0
WORKDIR /usr/src

# hadolint/hadolint - DL4006
SHELL ["/bin/sh", "-eo", "pipefail", "-c"]

RUN test "$TARGETARCH" = amd64 \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
    && rm -rf /var/lib/apt/lists/*

RUN asset=codex-x86_64-unknown-linux-musl \
    && mkdir -p /tmp/codex-release /out \
    && curl -q -f -SsL --proto '=https' --retry 3 --output /tmp/codex.tar.gz \
        "https://github.com/openai/codex/releases/download/rust-v${CODEX_VERSION}/$asset.tar.gz" \
    && printf '%s  %s\n' "$CODEX_SHA256" /tmp/codex.tar.gz | sha256sum --check --strict \
    && tar -xzf /tmp/codex.tar.gz -C /tmp/codex-release "$asset" \
    && install -m 0755 "/tmp/codex-release/$asset" /out/codex \
    && install -d -m 0750 -o 0 -g 65532 /out/etc_codex \
    && install -d -m 0750 -o 65532 -g 65532 /out/app


### distroless
FROM ${RUNTIME_IMAGE} AS application
LABEL maintainer="mindhunter86 <mindhunter86@vkom.cc>"

USER 0:0

# common production-ready env
ENV TZ=Etc/UTC \
  TMPDIR=/tmp \
  CODEX_HOME=/app \
  SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt

COPY --from=build /out/codex /usr/local/bin/codex
COPY --from=build --chmod=0750 --chown=0:65532 /out/etc_codex /etc/codex
COPY --from=build --chmod=0750 --chown=65532:65532 /out/app /app
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
# COPY --chmod=0644 skills/openobserve-oss/SKILL.md /etc/codex/skills/openobserve-oss/SKILL.md

USER 65532
WORKDIR /app
ENTRYPOINT ["/usr/local/bin/codex"]
CMD ["--help"]

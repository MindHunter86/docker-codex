# syntax=docker/dockerfile:1

ARG BUILDER_IMAGE=debian:13-slim
ARG RUNTIME_IMAGE=gcr.io/distroless/static-debian13:nonroot
ARG BUSYBOX_IMAGE=busybox:1.37.0-uclibc

### busybox for cron
FROM ${BUSYBOX_IMAGE} AS busybox
LABEL maintainer="mindhunter86 <mindhunter86@vkom.cc>"
RUN mkdir -p /bb/bin \
  && cp /bin/busybox /bb/bin/busybox \
  && ln -s /bin/busybox /bb/bin/sh


### codex download
FROM --platform=$BUILDPLATFORM ${BUILDER_IMAGE} AS build
LABEL maintainer="mindhunter86 <mindhunter86@vkom.cc>"

ARG TARGETARCH
ARG CODEX_VERSION=0.172.0
ARG CODEX_SHA256=a2342a8f7f68f088be30620ccfe9cb84162c93a6b56177855961cda3ed6be392
ARG CODEX_CODE_MODE_HOST_SHA256=20b0a4bcf332415a5997914c943d04af6c3627af0c379fdbf65400550e352bb4
ARG UPX_VERSION=5.3.1
ARG UPX_SHA256=a559745c9de96101f77cab4a71c396556181b748fcade73e51cc5a6268dcecad
ARG JQ_VERSION=1.8.2
ARG JQ_SHA256=b1c22172dd303f3be49e935aa56aa48a8b7a46e0bc838b4997d3bb451495870f
ARG CURL_VERSION=8.23.0-1
ARG CURL_SHA256=2e0c54ba696afd0df1e899e4344fa63d53d73107f9ac08173314d9be85bc76fd

USER 0:0
WORKDIR /usr/src

# hadolint/hadolint - DL4006
SHELL ["/bin/sh", "-eo", "pipefail", "-c"]

RUN test "$TARGETARCH" = amd64 \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

RUN asset=codex-x86_64-unknown-linux-musl \
    && mkdir -p /tmp/codex-release /out \
    && curl -q -f -SsL --proto '=https' --retry 3 --output /tmp/codex.tar.gz \
        "https://github.com/openai/codex/releases/download/rust-v${CODEX_VERSION}/$asset.tar.gz" \
    && printf '%s  %s\n' "$CODEX_SHA256" /tmp/codex.tar.gz | sha256sum --check --strict \
    && tar -xzf /tmp/codex.tar.gz -C /tmp/codex-release "$asset" \
    && install -m 0755 "/tmp/codex-release/$asset" /out/codex \
    && install -d -m 0750 -o 0 -g 65532 /out/etc_codex \
    && install -d -m 0755 /out/etc_crontabs \
    && install -d -m 0750 -o 65532 -g 65532 /out/app

RUN asset=codex-code-mode-host-x86_64-unknown-linux-musl \
    && curl -q -f -SsL --proto '=https' --retry 3 \
        --output "/tmp/$asset.tar.gz" \
        "https://github.com/openai/codex/releases/download/rust-v${CODEX_VERSION}/$asset.tar.gz" \
    && printf '%s  %s\n' "$CODEX_CODE_MODE_HOST_SHA256" "/tmp/$asset.tar.gz" \
        | sha256sum --check --strict \
    && tar -xzf "/tmp/$asset.tar.gz" -C /tmp "$asset" \
    && install -m 0755 "/tmp/$asset" /out/codex-code-mode-host \
    && rm -f "/tmp/$asset.tar.gz" "/tmp/$asset"

RUN asset="upx-${UPX_VERSION}-amd64_linux" \
    && curl -q -f -SsL --proto '=https' --retry 3 --output /tmp/upx.tar.xz \
        "https://github.com/upx/upx/releases/download/v${UPX_VERSION}/$asset.tar.xz" \
    && printf '%s  %s\n' "$UPX_SHA256" /tmp/upx.tar.xz | sha256sum --check --strict \
    && tar -xJf /tmp/upx.tar.xz -C /tmp "$asset/upx" \
    && "/tmp/$asset/upx" --best --lzma /out/codex /out/codex-code-mode-host \
    && "/tmp/$asset/upx" -t /out/codex /out/codex-code-mode-host \
    && /out/codex --version \
    && /out/codex-code-mode-host --help >/dev/null \
    && rm -rf /tmp/upx.tar.xz "/tmp/$asset"

RUN curl -q -f -SsL --proto '=https' --retry 3 --output /out/jq \
        "https://github.com/jqlang/jq/releases/download/jq-${JQ_VERSION}/jq-linux-amd64" \
    && printf '%s  %s\n' "$JQ_SHA256" /out/jq | sha256sum --check --strict \
    && chmod 0755 /out/jq \
    && /out/jq --version

RUN curl -q -f -SsL --proto '=https' --retry 3 --output /tmp/static-curl.tar.xz \
        "https://github.com/stunnel/static-curl/releases/download/${CURL_VERSION}/curl-linux-x86_64-musl-${CURL_VERSION}.tar.xz" \
    && printf '%s  %s\n' "$CURL_SHA256" /tmp/static-curl.tar.xz | sha256sum --check --strict \
    && tar -xJOf /tmp/static-curl.tar.xz curl > /out/curl \
    && chmod 0755 /out/curl \
    && /out/curl --version \
    && rm -f /tmp/static-curl.tar.xz


### distroless
FROM ${RUNTIME_IMAGE} AS application
LABEL maintainer="mindhunter86 <mindhunter86@vkom.cc>"

USER 0:0

# common production-ready env
ENV TZ=Etc/UTC \
  TMPDIR=/tmp \
  CODEX_HOME=/app \
  SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt

# CA file
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt

# sh is a requirement for custom sh scripts like CPU pinning utilities
# also we need crond, so busybox looks very good here
COPY --from=busybox /bb/bin/ /bin/
COPY --from=build /out/jq /bin/jq
COPY --from=build /out/curl /bin/curl

# codex bins and wddirs
COPY --from=build /out/codex /usr/local/bin/codex
COPY --from=build /out/codex-code-mode-host /usr/local/bin/codex-code-mode-host
COPY --from=build --chmod=0750 --chown=0:65532 /out/etc_codex /etc/codex
COPY --from=build --chmod=0755 --chown=0:0 /out/etc_crontabs /etc/crontabs
COPY --from=build --chmod=0750 --chown=65532:65532 /out/app /app
# COPY --chmod=0644 skills/openobserve-oss/SKILL.md /etc/codex/skills/openobserve-oss/SKILL.md
# COPY --chown=0:0 --chmod=0644 crontab /etc/crontabs/nonroot

WORKDIR /app
ENTRYPOINT ["/usr/bin/busybox", "crond"]
CMD ["-f", "-L", "/dev/stderr", "-c", "/etc/crontabs"]

# crontab example
# SHELL=/usr/bin/sh
# MAILTO=
# 5 0 * * * cd /app && exec /usr/local/bin/codex exec --ephemeral --skip-git-repo-check - < /etc/codex/prompt.txt

# --cap-add=SETUID --cap-add=SETGID is required

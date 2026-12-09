ARG MASTODON_VERSION=v5.0.0

FROM ghcr.io/mastodon/mastodon:${MASTODON_VERSION}

USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends --only-upgrade \
        libc-bin=2.41-12+deb13u6 \
        libssl3t64=3.5.10-1~deb13u1 \
        openssl=3.5.10-1~deb13u1 \
        openssl-provider-legacy=3.5.10-1~deb13u1 \
    && rm -rf /var/lib/apt/lists/*

USER mastodon

ARG MASTODON_VERSION
ARG GIT_SHA=unknown
ARG BUILD_DATE=unknown

LABEL org.opencontainers.image.title="mastodon" \
      org.opencontainers.image.description="Mastodon web and sidekiq image with pipeline version marker" \
      org.opencontainers.image.source="https://github.com/mastodon/mastodon" \
      org.opencontainers.image.version="${MASTODON_VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.created="${BUILD_DATE}"

ENV RAILS_SERVE_STATIC_FILES=true

COPY --chmod=0644 <<EOT /opt/mastodon/public/version.txt
mastodon=${MASTODON_VERSION}
git_sha=${GIT_SHA}
build_date=${BUILD_DATE}
EOT

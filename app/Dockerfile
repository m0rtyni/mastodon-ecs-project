ARG MASTODON_VERSION=v5.0.0

FROM ghcr.io/mastodon/mastodon:${MASTODON_VERSION} AS gem-patch

USER root

# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential \
    && gem install websocket-driver \
        --version 0.9.2 \
        --install-dir /tmp/gem-patch \
        --ignore-dependencies \
        --no-document \
    && rm -rf /var/lib/apt/lists/*

USER mastodon

FROM ghcr.io/mastodon/mastodon:${MASTODON_VERSION}

USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends --only-upgrade \
        libc-bin=2.41-12+deb13u6 \
        libssl3t64=3.5.10-1~deb13u1 \
        openssl=3.5.10-1~deb13u1 \
        openssl-provider-legacy=3.5.10-1~deb13u1 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=gem-patch /tmp/gem-patch/ /usr/local/bundle/

RUN grep -q 'websocket-driver (0.9.1)' Gemfile.lock \
    && sed -i 's/websocket-driver (0.9.1)/websocket-driver (0.9.2)/' Gemfile.lock \
    && gem uninstall websocket-driver \
        --version 0.9.1 \
        --install-dir /usr/local/bundle \
        --ignore-dependencies \
        --executables

USER mastodon

RUN bundle check \
    && bundle exec ruby -e 'require "websocket/driver"; abort unless Gem.loaded_specs["websocket-driver"].version.to_s == "0.9.2"'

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

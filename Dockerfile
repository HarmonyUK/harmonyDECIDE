# Harmony's Decidim (epic harmony-ops-f3ad0d, plan doc-njn task 6).
# Built from SocFed's Dockerfile. Unlike SocFed's, the source is copied in and the
# assets are precompiled at build time, so a running container needs no bind mount.
#
# Versions from the upstream v0.32.3 tag: Ruby 3.4.7, Node 22.14.0 or later.
# BUNDLE_WITHOUT="" builds an image with the development and test gems, for
# running the tests locally.

ARG RUBY_VERSION=3.4.7

FROM ruby:${RUBY_VERSION}-slim-bookworm AS base
ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    BUNDLE_PATH=/usr/local/bundle \
    RAILS_ENV=production \
    RAILS_LOG_TO_STDOUT=1 \
    RAILS_SERVE_STATIC_FILES=1
RUN apt-get update && apt-get install -y --no-install-recommends \
        libpq5 libvips42 libyaml-0-2 tzdata curl ca-certificates postgresql-client \
    && apt-get clean && rm -rf /var/lib/apt/lists/*
WORKDIR /app

FROM base AS deps
ARG BUNDLE_WITHOUT=development:test
ENV BUNDLE_WITHOUT=${BUNDLE_WITHOUT}
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential git gnupg libpq-dev libyaml-dev libffi-dev libicu-dev zlib1g-dev \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
         | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" \
         > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update && apt-get install -y --no-install-recommends nodejs \
    && apt-get clean && rm -rf /var/lib/apt/lists/*
COPY Gemfile Gemfile.lock ./
COPY decidim-keycloak ./decidim-keycloak
RUN bundle install --jobs 4 && rm -rf /usr/local/bundle/cache
COPY package.json package-lock.json ./
RUN npm ci

FROM deps AS build
COPY . .
RUN SECRET_KEY_BASE_DUMMY=1 bin/rails assets:precompile

FROM base AS app
ARG BUNDLE_WITHOUT=development:test
ENV BUNDLE_WITHOUT=${BUNDLE_WITHOUT}
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build /app /app
RUN rm -rf node_modules tmp/cache \
    && useradd --create-home --uid 1000 decidim \
    && mkdir -p tmp/pids tmp/sockets log storage \
    && chown -R decidim:decidim tmp log storage public
USER decidim
COPY --chmod=755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
EXPOSE 3000
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]

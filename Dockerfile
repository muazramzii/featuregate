# syntax=docker/dockerfile:1

# Stages
#   base         runtime libraries shared by every other stage
#   toolchain    compilers and headers needed to install native gems
#   development  all gem groups plus Chromium, used by compose and the test suite
#   build        production gems and precompiled assets
#   production   final image: no compilers, no test gems, non-root user (default)

ARG RUBY_VERSION=3.4.13
FROM docker.io/library/ruby:${RUBY_VERSION}-slim-trixie AS base
WORKDIR /rails
# Same signed packages from any Debian mirror; override when the default is slow.
ARG DEBIAN_MIRROR=deb.debian.org
RUN sed -i "s|deb.debian.org|${DEBIAN_MIRROR}|g" /etc/apt/sources.list.d/debian.sources
RUN apt-get update -qq \
  && apt-get install --no-install-recommends -y curl libjemalloc2 libyaml-0-2 postgresql-client \
  && ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so \
  && rm -rf /var/lib/apt/lists/*
ENV BUNDLE_PATH=/usr/local/bundle \
    LD_PRELOAD=/usr/local/lib/libjemalloc.so
RUN groupadd --system --gid 1000 rails \
  && useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash

FROM base AS toolchain
RUN apt-get update -qq \
  && apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config \
  && rm -rf /var/lib/apt/lists/*

FROM toolchain AS development
RUN apt-get update -qq \
  && apt-get install --no-install-recommends -y chromium fonts-inter fonts-liberation \
  && rm -rf /var/lib/apt/lists/*
ENV RAILS_ENV=development \
    BUNDLE_JOBS=8 \
    BROWSER_PATH=/usr/bin/chromium
COPY Gemfile Gemfile.lock* ./
RUN bundle install \
  && rm -rf "${BUNDLE_PATH}"/ruby/*/cache \
  && mkdir -p log tmp storage \
  && chown -R rails:rails /rails "${BUNDLE_PATH}"
USER 1000:1000
COPY --chown=1000:1000 . .
EXPOSE 3000
CMD ["bin/rails", "server", "-b", "0.0.0.0"]

FROM toolchain AS build
ENV RAILS_ENV=production \
    BUNDLE_DEPLOYMENT=1 \
    BUNDLE_WITHOUT=development:test \
    BUNDLE_JOBS=8
COPY Gemfile Gemfile.lock ./
RUN bundle install \
  && rm -rf ~/.bundle "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git \
  && bundle exec bootsnap precompile -j 1 --gemfile
COPY . .
RUN bundle exec bootsnap precompile -j 1 app/ lib/ \
  && SECRET_KEY_BASE_DUMMY=1 FEATUREGATE_API_KEY_PEPPER=asset-build-only ./bin/rails assets:precompile

FROM base AS production
ENV RAILS_ENV=production \
    BUNDLE_DEPLOYMENT=1 \
    BUNDLE_WITHOUT=development:test
COPY --from=build --chown=1000:1000 /usr/local/bundle /usr/local/bundle
COPY --from=build --chown=1000:1000 /rails /rails
USER 1000:1000
ENTRYPOINT ["/rails/bin/docker-entrypoint"]
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=3s --start-period=30s --retries=5 \
  CMD curl -fsS http://127.0.0.1:3000/health/live || exit 1
CMD ["./bin/rails", "server", "-b", "0.0.0.0"]

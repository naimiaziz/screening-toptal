# syntax=docker/dockerfile:1.7
#
# Container images for the Conduit platform, built once per commit and promoted
# unchanged from staging to production (tag = git sha, digest pinned at deploy time).
#
#   api    the Express/Prisma API (ECS service behind the ALB)
#   tools  one-off and scheduled jobs: database migrations, daily pg_dump backup,
#          weekly restore verification, manual restore (ECS RunTask / EventBridge Scheduler)
#
# Build from the repository root (see ops/scripts/ci/build-images.sh):
#   docker build -f ops/docker/Dockerfile --target api   --build-arg APP_VERSION=<sha> .
#   docker build -f ops/docker/Dockerfile --target tools --build-arg APP_VERSION=<sha> .

ARG NODE_IMAGE=node:22-bookworm-slim

# ------------------------------------------------------------------ build
FROM ${NODE_IMAGE} AS build
# openssl: Prisma detects the OpenSSL version to pick its query engine
RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src/apps/backend

COPY apps/backend/package.json apps/backend/package-lock.json ./
RUN npm ci --no-audit --no-fund

COPY apps/backend/ ./
RUN NX_DAEMON=false npx nx build api --skip-nx-cache

# Production tree: compiled API + production dependencies + Prisma client generated
# for this (Linux) platform. Same layout the API has always run from.
RUN mkdir -p /out/api \
    && cp -a dist/api/. /out/api/ \
    && cp -a src/prisma /out/api/prisma \
    && rm -f /out/api/prisma/seed.ts \
    && cd /out/api \
    && npm ci --omit=dev --no-audit --no-fund \
    && node /src/apps/backend/node_modules/prisma/build/index.js generate --schema prisma/schema.prisma \
    && npm cache clean --force

# ------------------------------------------------------------------ api
FROM ${NODE_IMAGE} AS api
ARG APP_VERSION=dev
RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates tini \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --system --gid 10001 conduit \
    && useradd --system --uid 10001 --gid conduit --no-create-home --shell /usr/sbin/nologin conduit
WORKDIR /app
COPY --from=build --chown=root:root /out/api/ ./
COPY --chmod=0755 ops/docker/api-entrypoint.sh /usr/local/bin/api-entrypoint
ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=3000 \
    APP_VERSION=${APP_VERSION}
LABEL org.opencontainers.image.title="conduit-api" \
      org.opencontainers.image.revision="${APP_VERSION}"
USER 10001:10001
EXPOSE 3000
# tini forwards SIGTERM so the API drains connections on ECS task stop
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/api-entrypoint"]
CMD ["node", "main.js"]

# ------------------------------------------------------------------ tools
FROM ${NODE_IMAGE} AS tools
ARG APP_VERSION=dev
ARG PRISMA_VERSION=4.16.2
ARG TARGETARCH
# PostgreSQL 16 client from the PGDG repository (Debian bookworm ships 15, and pg_dump
# must not be older than the RDS server), AWS CLI v2, jq.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl gnupg jq unzip openssl \
    && install -d /usr/share/postgresql-common/pgdg \
    && curl -fsSL -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc https://www.postgresql.org/media/keys/ACCC4CF8.asc \
    && echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt bookworm-pgdg main" > /etc/apt/sources.list.d/pgdg.list \
    && apt-get update && apt-get install -y --no-install-recommends postgresql-client-16 \
    && case "${TARGETARCH:-amd64}" in arm64) awsarch=aarch64 ;; *) awsarch=x86_64 ;; esac \
    && curl -fsSL -o /tmp/awscli.zip "https://awscli.amazonaws.com/awscli-exe-linux-${awsarch}.zip" \
    && unzip -q /tmp/awscli.zip -d /tmp && /tmp/aws/install && rm -rf /tmp/aws /tmp/awscli.zip \
    && apt-get purge -y gnupg unzip && apt-get autoremove -y && rm -rf /var/lib/apt/lists/* \
    && groupadd --system --gid 10001 conduit \
    && useradd --system --uid 10001 --gid conduit --no-create-home --shell /usr/sbin/nologin conduit

# Prisma CLI pinned to the application's version, for `migrate deploy`
RUN mkdir -p /opt/conduit/prisma-cli && cd /opt/conduit/prisma-cli \
    && npm init -y >/dev/null && npm install --no-audit --no-fund "prisma@${PRISMA_VERSION}" \
    && PRISMA_HIDE_UPDATE_MESSAGE=1 ./node_modules/.bin/prisma --version \
    && npm cache clean --force

# The release's schema and migrations: the tools image of a release migrates to exactly that release.
COPY --from=build /out/api/prisma /opt/conduit/prisma
COPY ops/scripts/backup/lib.sh ops/scripts/backup/db-backup.sh ops/scripts/backup/db-restore.sh \
     ops/scripts/backup/verify-backup.sh ops/scripts/backup/run-migrations.sh /usr/local/lib/conduit/
COPY ops/db/roles.sql /usr/local/lib/conduit/roles.sql
RUN chmod 0755 /usr/local/lib/conduit/*.sh \
    && ln -s /usr/local/lib/conduit/db-backup.sh /usr/local/bin/conduit-db-backup \
    && ln -s /usr/local/lib/conduit/db-restore.sh /usr/local/bin/conduit-db-restore \
    && ln -s /usr/local/lib/conduit/verify-backup.sh /usr/local/bin/conduit-verify-backup \
    && ln -s /usr/local/lib/conduit/run-migrations.sh /usr/local/bin/conduit-migrate \
    && echo "${APP_VERSION}" > /opt/conduit/VERSION

ENV APP_VERSION=${APP_VERSION} \
    CONDUIT_PRISMA_DIR=/opt/conduit/prisma \
    PRISMA_HIDE_UPDATE_MESSAGE=1 \
    CHECKPOINT_DISABLE=1 \
    HOME=/tmp \
    PGSSLMODE=require
LABEL org.opencontainers.image.title="conduit-tools" \
      org.opencontainers.image.revision="${APP_VERSION}"
USER 10001:10001
WORKDIR /tmp
CMD ["conduit-migrate"]

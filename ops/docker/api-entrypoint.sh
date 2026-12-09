#!/bin/sh
# Entrypoint of the API image. ECS injects the database coordinates as separate
# variables (DB_HOST, DB_PORT, DB_NAME, DB_USER, DB_PASSWORD - read from Secrets Manager
# by the ECS agent, never baked into the image or the task definition); Prisma wants a
# single DATABASE_URL, so it is assembled here with the credentials URL-encoded.
# A DATABASE_URL given explicitly (CI, local runs) is used as-is.
set -eu

if [ -z "${DATABASE_URL:-}" ] && [ -n "${DB_HOST:-}" ]; then
  enc() { node -e 'process.stdout.write(encodeURIComponent(process.argv[1]))' "$1"; }
  DATABASE_URL="postgresql://$(enc "${DB_USER:?}"):$(enc "${DB_PASSWORD:?}")@${DB_HOST}:${DB_PORT:-5432}/${DB_NAME:?}?schema=public&sslmode=${PGSSLMODE:-require}&connection_limit=${DB_POOL_SIZE:-10}&pool_timeout=10"
  export DATABASE_URL
fi
unset DB_PASSWORD

exec "$@"

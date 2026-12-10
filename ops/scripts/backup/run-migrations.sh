#!/usr/bin/env bash
# Apply database migrations for a release (and keep the least-privilege app role in shape).
#
#   conduit-migrate [--status]
#
# Runs as a one-off ECS task from the release's own "tools" image, started by
# ops/scripts/deploy/deploy.sh BEFORE the new API version is rolled out. The image
# carries the release's prisma/ directory (schema + SQL migrations) in
# $CONDUIT_PRISMA_DIR, so a tools image always migrates to exactly its own release.
# Migrations must be backward compatible with the previous release (expand/contract)
# because old and new API tasks overlap during a rolling deployment.
set -Eeuo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
# shellcheck source=ops/scripts/backup/lib.sh
. "$HERE/lib.sh"

mode="${1:-deploy}"
PRISMA_DIR="${CONDUIT_PRISMA_DIR:-/opt/conduit/prisma}"
PRISMA="${PRISMA_BIN:-/opt/conduit/prisma-cli/node_modules/.bin/prisma}"
ROLES_SQL="${ROLES_SQL:-$HERE/roles.sql}"
release="${APP_VERSION:-unknown}"

[ -f "$PRISMA_DIR/schema.prisma" ] || die "no schema at $PRISMA_DIR/schema.prisma"

pg_master_env
urlenc() { jq -rn --arg v "$1" '$v|@uri'; }
db_user_enc="$(urlenc "$PGUSER")"
db_pass_enc="$(urlenc "$PGPASSWORD")"
DATABASE_URL="postgresql://${db_user_enc}:${db_pass_enc}@${PGHOST}:${PGPORT}/${PGDATABASE}?schema=public&sslmode=require&connection_limit=2"
export DATABASE_URL
export PRISMA_HIDE_UPDATE_MESSAGE=1

apply_roles() {
  psql -v ON_ERROR_STOP=1 -v app_password="$APP_DB_PASSWORD" -v dbname="$APP_DB_NAME" -f "$ROLES_SQL" >/dev/null
  log info "application role and grants are in place"
}

if [ "$mode" = "--status" ]; then
  "$PRISMA" migrate status --schema "$PRISMA_DIR/schema.prisma"
  exit 0
fi

apply_roles # role must exist before the first API task starts, default privileges before tables are created
log info "applying migrations for release $release"
"$PRISMA" migrate deploy --schema "$PRISMA_DIR/schema.prisma"
apply_roles # explicit grants on whatever the migrations just created
log info "migrations for release $release applied"

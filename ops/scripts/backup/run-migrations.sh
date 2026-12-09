#!/usr/bin/env bash
# Apply database migrations for a release (and keep the least-privilege app role in shape).
#
#   conduit-migrate <release-sha> [--status]
#
# Run by the pipeline through SSM Run Command on the ops node, BEFORE the new
# application version is rolled out. The release's prisma/ directory (schema +
# SQL migrations) is fetched from the artifact bucket, so the ops node does not
# have to be running the new release. Migrations must be backward compatible with
# the previous release (expand/contract) because old and new nodes overlap during a rolling deploy.
set -Eeuo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
# shellcheck source=ops/scripts/backup/lib.sh
. "$HERE/lib.sh"

sha="${1:?usage: conduit-migrate <release-sha> [--status]}"
mode="${2:-deploy}"
: "${ARTIFACTS_BUCKET:?ARTIFACTS_BUCKET is not set}"
PRISMA="/opt/conduit/prisma-cli/node_modules/.bin/prisma"
ROLES_SQL="/usr/local/lib/conduit/roles.sql"

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

fetch_verified "s3://$ARTIFACTS_BUCKET/releases/$sha/prisma.tar.gz" "$workdir/prisma.tar.gz"
tar -xzf "$workdir/prisma.tar.gz" -C "$workdir"
[ -f "$workdir/prisma/schema.prisma" ] || die "release $sha has no prisma/schema.prisma"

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
  "$PRISMA" migrate status --schema "$workdir/prisma/schema.prisma"
  exit 0
fi

apply_roles # role must exist before the first app node boots, default privileges before tables are created
log info "applying migrations for release $sha"
"$PRISMA" migrate deploy --schema "$workdir/prisma/schema.prisma"
apply_roles # explicit grants on whatever the migrations just created
log info "migrations for $sha applied"

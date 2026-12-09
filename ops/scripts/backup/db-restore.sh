#!/usr/bin/env bash
# Restore a logical dump into a NEW database on the live RDS instance.
#
#   conduit-db-restore [--from s3://bucket/key.dump | --from latest] [--target-db NAME] [--swap]
#
# Default target is "conduit_restored" - the live database is never touched unless
# --swap is given. --swap renames conduit -> conduit_old_<ts> and the restored DB
# -> conduit (instant, reversible by renaming back). Stop the app first
# (ops/scripts/runtime/stop.sh <env>) so nothing writes during the swap.
# For point-in-time recovery use ops/scripts/backup/rds-pitr-restore.sh instead.
set -Eeuo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
# shellcheck source=ops/scripts/backup/lib.sh
. "$HERE/lib.sh"

from="latest"
target="conduit_restored"
swap=0
while [ $# -gt 0 ]; do
  case "$1" in
    --from) from="$2"; shift 2 ;;
    --target-db) target="$2"; shift 2 ;;
    --swap) swap=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" 2 ;;
  esac
done

: "${DUMPS_BUCKET:?DUMPS_BUCKET is not set}"
pg_master_env
live="$PGDATABASE"
[ "$target" != "$live" ] || die "refusing to restore over the live database ($live); use --swap"

[ "$from" = "latest" ] && from="$(latest_dump_uri)"
workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
dump="$workdir/restore.dump"
fetch_verified "$from" "$dump"

psql -d postgres -qc "DROP DATABASE IF EXISTS \"$target\" WITH (FORCE)"
psql -d postgres -qc "CREATE DATABASE \"$target\""
log info "restoring $from into $target"
pg_restore --dbname "$target" --no-owner --no-privileges --exit-on-error --jobs 2 "$dump"
psql -d "$target" -qc 'ANALYZE'
log info "restore into $target complete"

if [ "$swap" = 1 ]; then
  old="${live}_old_$(date -u +%Y%m%d%H%M%S)"
  log warn "swapping: $live -> $old, $target -> $live"
  psql -d postgres -qc "ALTER DATABASE \"$live\" WITH ALLOW_CONNECTIONS false"
  psql -d postgres -qc "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$live' AND pid <> pg_backend_pid()" >/dev/null
  psql -d postgres -qc "ALTER DATABASE \"$live\" RENAME TO \"$old\""
  psql -d postgres -qc "ALTER DATABASE \"$target\" RENAME TO \"$live\""
  psql -d postgres -qc "ALTER DATABASE \"$old\" WITH ALLOW_CONNECTIONS true"
  # Re-apply the application role grants on the restored objects.
  psql -d "$live" -v app_password="$(jq -r .password <<<"$(secret_json "$DB_APP_SECRET_ARN")")" \
    -v dbname="$live" -f /usr/local/lib/conduit/roles.sql >/dev/null
  log warn "swap done. Previous data kept as $old - drop it once you are satisfied."
fi

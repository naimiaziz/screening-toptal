#!/usr/bin/env bash
# Proves that backups are *restorable*, not merely present:
#   latest dump is fresh -> checksum matches -> archive readable ->
#   restored into a scratch database -> schema + data sanity checks -> scratch DB dropped.
# Runs weekly as a scheduled ECS task (EventBridge Scheduler). Emits RestoreVerified;
# a CloudWatch alarm fires when no verification succeeded for 8 days.
set -Eeuo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
# shellcheck source=ops/scripts/backup/lib.sh
. "$HERE/lib.sh"

MAX_AGE_HOURS="${MAX_AGE_HOURS:-30}"
start="$(date +%s)"
workdir="$(mktemp -d)"
scratch="conduit_verify_$(date -u +%Y%m%d%H%M%S)"
created=0

cleanup() {
  if [ "$created" = 1 ]; then
    psql -d postgres -qc "DROP DATABASE IF EXISTS \"$scratch\" WITH (FORCE)" || log warn "could not drop $scratch"
  fi
  rm -rf "$workdir"
}
on_error() {
  log error "restore verification FAILED at line $1"
  metric RestoreVerified 0
  cleanup
}
trap 'on_error $LINENO' ERR
trap cleanup EXIT

: "${DUMPS_BUCKET:?DUMPS_BUCKET is not set}"
pg_master_env

uri="$(latest_dump_uri)"
pointer="$(aws s3 cp --only-show-errors "s3://$DUMPS_BUCKET/$ENVIRONMENT/latest.json" -)"
created_at="$(jq -r .created <<<"$pointer")"
created_epoch="$(date -u -d "${created_at:0:4}-${created_at:4:2}-${created_at:6:2} ${created_at:9:2}:${created_at:11:2}:${created_at:13:2}" +%s)"
age_hours="$((($(date +%s) - created_epoch) / 3600))"
[ "$age_hours" -le "$MAX_AGE_HOURS" ] || die "latest dump is ${age_hours}h old (limit ${MAX_AGE_HOURS}h)"

dump="$workdir/latest.dump"
fetch_verified "$uri" "$dump"
pg_restore --list "$dump" >/dev/null

log info "restoring $uri into scratch database $scratch"
psql -d postgres -qc "CREATE DATABASE \"$scratch\""
created=1
pg_restore --dbname "$scratch" --no-owner --no-privileges --exit-on-error --jobs 2 "$dump"

# Sanity: the application's tables exist and are readable; counts are logged for trend/forensics.
for table in '"User"' '"Article"' '"Comment"' '"Tag"'; do
  count="$(psql -d "$scratch" -Atc "SELECT count(*) FROM $table")"
  log info "restored $table rows=$count"
done
migrations="$(psql -d "$scratch" -Atc 'SELECT count(*) FROM _prisma_migrations WHERE finished_at IS NOT NULL')"
[ "$migrations" -ge 1 ] || die "restored database has no applied migrations"

duration="$(($(date +%s) - start))"
metric RestoreVerified 1
metric RestoreDurationSeconds "$duration" Seconds
log info "restore verification ok (dump age ${age_hours}h, ${duration}s)"

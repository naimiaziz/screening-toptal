#!/usr/bin/env bash
# Daily logical backup of the Conduit database.
#   pg_dump (custom format, compressed) -> validated -> S3 (SSE-KMS, versioned,
#   replicated to the DR region) + checksum sidecar + latest.json pointer.
# Runs as a scheduled ECS task (EventBridge Scheduler, 01:30 UTC). Also safe to run by hand:
#   ops/scripts/runtime/run-job.sh <env> backup
# Emits Conduit/Backup DumpSuccess / DumpSizeBytes / DumpDurationSeconds.
set -Eeuo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
# shellcheck source=ops/scripts/backup/lib.sh
. "$HERE/lib.sh"

start="$(date +%s)"
workdir="$(mktemp -d)"
cleanup() { rm -rf "$workdir"; }
on_error() {
  log error "backup FAILED at line $1"
  metric DumpSuccess 0
  cleanup
}
trap 'on_error $LINENO' ERR
trap cleanup EXIT

: "${DUMPS_BUCKET:?DUMPS_BUCKET is not set}"
pg_master_env

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
file="$workdir/conduit-$ENVIRONMENT-$stamp.dump"
key="$ENVIRONMENT/daily/$(date -u +%Y/%m/%d)/$(basename "$file")"

log info "dumping $PGDATABASE@$PGHOST ($(psql -Atc 'show server_version'))"
pg_dump --format=custom --compress=6 --no-owner --no-privileges --file "$file"

size="$(stat -c %s "$file")"
[ "$size" -gt 2048 ] || die "dump is suspiciously small ($size bytes)"
pg_restore --list "$file" >/dev/null || die "dump is not a readable archive"
(cd "$workdir" && sha256sum "$(basename "$file")") >"$file.sha256"

aws s3 cp --only-show-errors "$file" "s3://$DUMPS_BUCKET/$key"
aws s3 cp --only-show-errors "$file.sha256" "s3://$DUMPS_BUCKET/$key.sha256"

jq -n --arg bucket "$DUMPS_BUCKET" --arg key "$key" --arg ts "$stamp" --argjson size "$size" \
  --arg sha "$(awk '{print $1}' "$file.sha256")" \
  '{bucket:$bucket, key:$key, created:$ts, size_bytes:$size, sha256:$sha}' |
  aws s3 cp --only-show-errors - "s3://$DUMPS_BUCKET/$ENVIRONMENT/latest.json"

duration="$(($(date +%s) - start))"
metric DumpSuccess 1
metric DumpSizeBytes "$size" Bytes
metric DumpDurationSeconds "$duration" Seconds
log info "backup ok: s3://$DUMPS_BUCKET/$key ($size bytes, ${duration}s)"

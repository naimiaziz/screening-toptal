#!/usr/bin/env bash
# Shared helpers for the ops-node scripts (backup, restore, verify, migrate).
# Sourced, never executed. Configuration comes from /etc/conduit/node.env, which
# Terraform user data writes (secret *ARNs* and bucket names - never secrets).
#
# shellcheck disable=SC2034  # variables are consumed by the sourcing script

set -Eeuo pipefail

CONDUIT_NODE_ENV="${CONDUIT_NODE_ENV:-/etc/conduit/node.env}"
if [ -r "$CONDUIT_NODE_ENV" ]; then
  set -a
  # shellcheck disable=SC1090
  . "$CONDUIT_NODE_ENV"
  set +a
fi
: "${ENVIRONMENT:?ENVIRONMENT is not set (is $CONDUIT_NODE_ENV present?)}"
: "${AWS_REGION:?AWS_REGION is not set}"
export AWS_DEFAULT_REGION="$AWS_REGION"

SCRIPT_NAME="$(basename "${BASH_SOURCE[1]:-$0}" .sh)"
LOG_DIR="${CONDUIT_OPS_LOG_DIR:-/var/log/conduit-ops}"
mkdir -p "$LOG_DIR" 2>/dev/null || true
if [ -w "$LOG_DIR" ]; then
  # Everything is also written to a local buffer that the CloudWatch agent ships
  # to the "ops" log group; the file is rotated hourly and is never the record of truth.
  exec > >(tee -a "$LOG_DIR/${SCRIPT_NAME}.log") 2>&1
fi

log() { # level message
  printf '{"ts":"%s","level":"%s","component":"%s","env":"%s","msg":"%s"}\n' \
    "$(date -u +%FT%TZ)" "$1" "$SCRIPT_NAME" "$ENVIRONMENT" "${2//\"/\'}"
}

die() {
  log error "$1"
  exit "${2:-1}"
}

# Publish a custom metric. Alarms on these metrics treat *missing data* as failure,
# so a script that never runs is detected as well as one that fails.
metric() { # name value [unit]
  aws cloudwatch put-metric-data --namespace Conduit/Backup \
    --metric-name "$1" --value "$2" --unit "${3:-Count}" \
    --dimensions "Environment=$ENVIRONMENT" >/dev/null || log warn "could not publish metric $1"
}

secret_json() { # secret-arn
  aws secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text
}

# Export libpq variables for the master user (owner of the schema, rds_superuser).
# host/port/dbname live in the app secret; the RDS-managed master secret only has user+password.
pg_master_env() {
  local app master
  app="$(secret_json "$DB_APP_SECRET_ARN")"
  master="$(secret_json "$DB_MASTER_SECRET_ARN")"
  PGHOST="$(jq -r .host <<<"$app")"
  PGPORT="$(jq -r .port <<<"$app")"
  PGDATABASE="$(jq -r .dbname <<<"$app")"
  PGUSER="$(jq -r .username <<<"$master")"
  PGPASSWORD="$(jq -r .password <<<"$master")"
  PGSSLMODE="${PGSSLMODE:-require}"
  export PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSSLMODE
  APP_DB_PASSWORD="$(jq -r .password <<<"$app")"
  APP_DB_NAME="$PGDATABASE"
}

# Download an S3 object and verify it against its .sha256 sidecar.
fetch_verified() { # s3://bucket/key local-path
  aws s3 cp --only-show-errors "$1" "$2"
  aws s3 cp --only-show-errors "$1.sha256" "$2.sha256"
  local expected actual
  expected="$(awk '{print $1}' "$2.sha256")"
  actual="$(sha256sum "$2" | awk '{print $1}')"
  [ "$expected" = "$actual" ] || die "checksum mismatch for $1 (expected $expected, got $actual)"
  log info "checksum ok for $1"
}

latest_dump_uri() {
  local pointer
  pointer="$(aws s3 cp --only-show-errors "s3://$DUMPS_BUCKET/$ENVIRONMENT/latest.json" -)" ||
    die "no latest.json pointer in s3://$DUMPS_BUCKET/$ENVIRONMENT/ - has a backup ever run?"
  jq -r '"s3://\(.bucket)/\(.key)"' <<<"$pointer"
}

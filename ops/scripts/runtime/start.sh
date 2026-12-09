#!/usr/bin/env bash
# Bring a stopped environment back: start the database if needed, then restore the
# capacity that stop.sh saved, and wait until the application tier is healthy.
#
#   ops/scripts/runtime/start.sh <env>
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: start.sh <env>}"
require_env "$env"

db="$(db_identifier "$env")"
state="$(aws rds describe-db-instances --db-instance-identifier "$db" --query 'DBInstances[0].DBInstanceStatus' --output text)"
case "$state" in
  stopped | stopping)
    # a stop may still be in progress; it must finish before it can be started
    [ "$state" = stopping ] && aws rds wait db-instance-available --db-instance-identifier "$db" 2>/dev/null || true
    log "starting database $db"
    aws rds start-db-instance --db-instance-identifier "$db" >/dev/null 2>&1 || true
    ;;
  *) log "database state: $state" ;;
esac
aws rds wait db-instance-available --db-instance-identifier "$db"

restore() { # asg default-min default-desired default-max
  local asg="$1" saved min desired max
  saved="$(ssm_value "/conduit/$env/runtime/saved-capacity-$asg")"
  if [ -z "$saved" ]; then
    log "$asg: nothing saved - leaving capacity as is"
    return 1
  fi
  min="$(jq .min <<<"$saved")"
  desired="$(jq .desired <<<"$saved")"
  max="$(jq .max <<<"$saved")"
  log "$asg: restoring min/desired/max $min/$desired/$max"
  aws autoscaling update-auto-scaling-group --auto-scaling-group-name "$asg" \
    --min-size "$min" --max-size "$max" --desired-capacity "$desired"
}

restore "$(asg_ops "$env")" || true
restore "$(asg_app "$env")" || die "no saved capacity for the app tier - run 'ops/scripts/deploy/deploy.sh $env <sha>' instead"

"$HERE/../ci/wait-instance-refresh.sh" "$(asg_app "$env")" --capacity-only --timeout 1200
log "environment $env is up: $(ssm_value "/conduit/$env/release/current")"

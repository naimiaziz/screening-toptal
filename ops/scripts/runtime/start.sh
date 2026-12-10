#!/usr/bin/env bash
# Bring a stopped environment back: start the database if needed, re-enable the scheduled
# jobs, restore the capacity that stop.sh saved, and wait until the API is healthy.
#
#   ops/scripts/runtime/start.sh <env>
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: start.sh <env>}"
require_env "$env"
cluster="$(ecs_cluster "$env")"
service="$(ecs_service "$env")"
resource="service/$cluster/$service"

db="$(db_identifier "$env")"
state="$(aws rds describe-db-instances --db-instance-identifier "$db" --query 'DBInstances[0].DBInstanceStatus' --output text)"
case "$state" in
  stopped | stopping)
    # a stop may still be in progress; it must finish before it can be started
    [ "$state" = stopping ] && aws rds wait db-instance-stopped --db-instance-identifier "$db" 2>/dev/null || true
    log "starting database $db"
    aws rds start-db-instance --db-instance-identifier "$db" >/dev/null 2>&1 || true
    ;;
  *) log "database state: $state" ;;
esac
aws rds wait db-instance-available --db-instance-identifier "$db"

for job in backup verify; do
  name="conduit-$env-$job"
  if aws scheduler get-schedule --name "$name" >/dev/null 2>&1; then
    aws scheduler get-schedule --name "$name" --output json |
      jq '{Name, GroupName, ScheduleExpression, ScheduleExpressionTimezone, FlexibleTimeWindow, Target, Description, State: "ENABLED"} | with_entries(select(.value != null))' >"${TMPDIR:-/tmp}/$name.json"
    aws scheduler update-schedule --cli-input-json "file://${TMPDIR:-/tmp}/$name.json" >/dev/null && log "enabled schedule $name"
    rm -f "${TMPDIR:-/tmp}/$name.json"
  fi
done

saved="$(ssm_value "/conduit/$env/runtime/saved-capacity")"
[ -n "$saved" ] || die "no saved capacity for $service - run 'ops/scripts/deploy/deploy.sh $env <sha>' instead"
min="$(jq .min <<<"$saved")"
max="$(jq .max <<<"$saved")"
desired="$(jq .desired <<<"$saved")"
[ "$desired" -ge "$min" ] || desired="$min"
log "$service: restoring min/desired/max $min/$desired/$max"
aws application-autoscaling register-scalable-target --service-namespace ecs --resource-id "$resource" \
  --scalable-dimension ecs:service:DesiredCount --min-capacity "$min" --max-capacity "$max"
aws ecs update-service --cluster "$cluster" --service "$service" --desired-count "$desired" >/dev/null

"$HERE/../ci/wait-ecs-deployment.sh" "$env" --timeout 1200
log "environment $env is up: $(ssm_value "/conduit/$env/release/current")"

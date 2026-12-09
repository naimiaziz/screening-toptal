#!/usr/bin/env bash
# Stop an environment to save money (nights / weekends for staging): the API service
# scales to zero, the scheduled jobs are paused and, optionally, the database is
# stopped. Data is preserved.
#
#   ops/scripts/runtime/stop.sh <env> [--stop-db] [--yes]
#
#   --stop-db   also stop the RDS instance (single-AZ only; AWS restarts it after 7 days)
#
# The previous capacity is saved in SSM (/conduit/<env>/runtime/saved-capacity) so that
# start.sh can put things back exactly as they were. What keeps costing money while
# stopped: NAT gateway, load balancer, WAF, CloudWatch (and the database unless --stop-db).
#
# Production is protected: it needs both ALLOW_PRODUCTION_STOP=yes in the environment AND --yes.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: stop.sh <env> [--stop-db] [--yes]}"
shift
require_env "$env"
stop_db=0
yes=0
while [ $# -gt 0 ]; do
  case "$1" in
    --stop-db) stop_db=1 ;;
    --yes) yes=1 ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

if [ "$env" = production ]; then
  [ "${ALLOW_PRODUCTION_STOP:-}" = yes ] && [ "$yes" = 1 ] ||
    die "refusing to stop production: set ALLOW_PRODUCTION_STOP=yes and pass --yes" 2
fi

cluster="$(ecs_cluster "$env")"
service="$(ecs_service "$env")"
resource="service/$cluster/$service"

target="$(aws application-autoscaling describe-scalable-targets --service-namespace ecs --resource-ids "$resource" --output json |
  jq -c '.ScalableTargets[0] // empty | {min: .MinCapacity, max: .MaxCapacity}')"
desired="$(aws ecs describe-services --cluster "$cluster" --services "$service" --query 'services[0].desiredCount' --output text 2>/dev/null || echo 0)"
if [ -z "$target" ]; then
  log "$service has no scalable target - is it deployed?"
elif [ "$(jq .max <<<"$target")" = 0 ]; then
  log "$service is already stopped"
else
  saved="$(jq -c --argjson d "$desired" '. + {desired: $d}' <<<"$target")"
  aws ssm put-parameter --name "/conduit/$env/runtime/saved-capacity" --type String --overwrite --value "$saved" >/dev/null
  log "$service: saved $saved and scaling to zero"
  aws application-autoscaling register-scalable-target --service-namespace ecs --resource-id "$resource" \
    --scalable-dimension ecs:service:DesiredCount --min-capacity 0 --max-capacity 0
  aws ecs update-service --cluster "$cluster" --service "$service" --desired-count 0 >/dev/null
fi

for job in backup verify; do
  name="conduit-$env-$job"
  if aws scheduler get-schedule --name "$name" >/dev/null 2>&1; then
    aws scheduler get-schedule --name "$name" --output json |
      jq '{Name, GroupName, ScheduleExpression, ScheduleExpressionTimezone, FlexibleTimeWindow, Target, Description, State: "DISABLED"} | with_entries(select(.value != null))' >"${TMPDIR:-/tmp}/$name.json"
    aws scheduler update-schedule --cli-input-json "file://${TMPDIR:-/tmp}/$name.json" >/dev/null && log "paused schedule $name"
    rm -f "${TMPDIR:-/tmp}/$name.json"
  fi
done

if [ "$stop_db" = 1 ]; then
  db="$(db_identifier "$env")"
  multi="$(aws rds describe-db-instances --db-instance-identifier "$db" --query 'DBInstances[0].MultiAZ' --output text)"
  [ "$multi" = False ] || die "$db is Multi-AZ and cannot be stopped" 2
  log "stopping database $db"
  aws rds stop-db-instance --db-instance-identifier "$db" >/dev/null
fi
log "stopped. Restart with: ops/scripts/runtime/start.sh $env"

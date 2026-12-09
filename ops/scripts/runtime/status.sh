#!/usr/bin/env bash
# One-screen health summary of an environment.
#
#   ops/scripts/runtime/status.sh <staging|production>
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: status.sh <staging|production>}"
require_env "$env"
cluster="$(ecs_cluster "$env")"
service="$(ecs_service "$env")"

echo "=== release ==="
echo "current : $(ssm_value "/conduit/$env/release/current")"
echo "api     : $(ssm_value "/conduit/$env/release/api-image")"
echo "tools   : $(ssm_value "/conduit/$env/release/tools-image")"
echo "previous: $(ssm_value "/conduit/$env/release/previous")"

echo
echo "=== ECS service $service ==="
aws ecs describe-services --cluster "$cluster" --services "$service" --output json 2>/dev/null |
  jq -r '.services[0] // empty |
    "status=\(.status) desired=\(.desiredCount) running=\(.runningCount) pending=\(.pendingCount)",
    (.deployments[] | "  deployment \(.status) \(.rolloutState // "") \(.taskDefinition | split("/") | last) running=\(.runningCount)/\(.desiredCount)"),
    "recent events:",
    (.events[:5][] | "  \(.createdAt)  \(.message)")' || echo "  (service not found)"
aws application-autoscaling describe-scalable-targets --service-namespace ecs \
  --resource-ids "service/$cluster/$service" --output json 2>/dev/null |
  jq -r '.ScalableTargets[0] // empty | "autoscaling: min=\(.MinCapacity) max=\(.MaxCapacity)"' || true

echo
echo "=== tasks ==="
tasks="$(aws ecs list-tasks --cluster "$cluster" --output json 2>/dev/null | jq -r '.taskArns[]?')"
if [ -n "$tasks" ]; then
  # shellcheck disable=SC2086  # one argument per task ARN
  aws ecs describe-tasks --cluster "$cluster" --tasks $tasks --output json |
    jq -r '.tasks[] | "  \(.taskArn | split("/") | last)  \(.group)  \(.lastStatus)  health=\(.healthStatus)  \(.availabilityZone)  \(.taskDefinitionArn | split("/") | last)"'
else
  echo "  none running"
fi

echo
echo "=== load balancer targets ==="
tg="$(aws elbv2 describe-target-groups --names "conduit-$env-app" --query 'TargetGroups[0].TargetGroupArn' --output text 2>/dev/null || true)"
if [ -n "$tg" ] && [ "$tg" != "None" ]; then
  aws elbv2 describe-target-health --target-group-arn "$tg" --output json |
    jq -r '.TargetHealthDescriptions[] | "  \(.Target.Id)  \(.TargetHealth.State)  \(.TargetHealth.Reason // "")"'
else
  echo "  (target group not found)"
fi

echo
echo "=== database ==="
aws rds describe-db-instances --db-instance-identifier "$(db_identifier "$env")" --output json 2>/dev/null |
  jq -r '.DBInstances[0] | "\(.DBInstanceIdentifier)  \(.DBInstanceStatus)  \(.DBInstanceClass)  multi-az=\(.MultiAZ)  storage=\(.AllocatedStorage)GiB  latest-restorable=\(.LatestRestorableTime)"' ||
  echo "  (database not found)"

echo
echo "=== latest backups ==="
aws rds describe-db-snapshots --db-instance-identifier "$(db_identifier "$env")" --output json 2>/dev/null |
  jq -r '[.DBSnapshots[] | select(.Status=="available")] | sort_by(.SnapshotCreateTime) | last // empty | "newest RDS snapshot: \(.DBSnapshotIdentifier) at \(.SnapshotCreateTime)"' || true
aws cloudwatch get-metric-statistics --namespace Conduit/Backup --metric-name DumpSuccess \
  --dimensions "Name=Environment,Value=$env" --start-time "$(iso_ago 2 days)" --end-time "$(date -u +%FT%TZ)" \
  --period 86400 --statistics Sum --output json 2>/dev/null |
  jq -r '"logical dumps (last 2 days): \([.Datapoints[].Sum] | add // 0) successful"' || true

echo
echo "=== alarms in ALARM state ==="
aws cloudwatch describe-alarms --alarm-name-prefix "conduit-$env-" --state-value ALARM --output json |
  jq -r '(.MetricAlarms[] | "  \(.AlarmName)  since \(.StateUpdatedTimestamp)"), (if (.MetricAlarms|length)==0 then "  none" else empty end)'

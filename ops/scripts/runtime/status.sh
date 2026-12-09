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
app="$(asg_app "$env")"
ops="$(asg_ops "$env")"

echo "=== release ==="
echo "current : $(ssm_value "/conduit/$env/release/current")  (ami $(ssm_value "/conduit/$env/release/ami"))"
echo "previous: $(ssm_value "/conduit/$env/release/previous")"

for g in "$app" "$ops"; do
  echo
  echo "=== auto scaling group $g ==="
  aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$g" --output json |
    jq -r '.AutoScalingGroups[0] |
      "min=\(.MinSize) desired=\(.DesiredCapacity) max=\(.MaxSize)",
      (.Instances[] | "  \(.InstanceId)  \(.AvailabilityZone)  \(.LifecycleState)  \(.HealthStatus)")'
  aws autoscaling describe-instance-refreshes --auto-scaling-group-name "$g" --max-records 1 --output json |
    jq -r '.InstanceRefreshes[0] // empty | "last refresh: \(.Status) \(.PercentageComplete // 0)% started \(.StartTime)"'
done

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
  --dimensions "Name=Environment,Value=$env" --start-time "$(date -u -d '2 days ago' +%FT%TZ)" --end-time "$(date -u +%FT%TZ)" \
  --period 86400 --statistics Sum --output json 2>/dev/null |
  jq -r '"logical dumps (last 2 days): \([.Datapoints[].Sum] | add // 0) successful"' || true

echo
echo "=== alarms in ALARM state ==="
aws cloudwatch describe-alarms --alarm-name-prefix "conduit-$env-" --state-value ALARM --output json |
  jq -r '(.MetricAlarms[] | "  \(.AlarmName)  since \(.StateUpdatedTimestamp)"), (if (.MetricAlarms|length)==0 then "  none" else empty end)'

#!/usr/bin/env bash
# Block until the rolling replacement of an Auto Scaling group finishes.
#
#   ops/scripts/ci/wait-instance-refresh.sh <asg-name> [--since <epoch>] [--timeout <seconds>] [--capacity-only]
#       --capacity-only: do not expect a refresh, just wait for the group to be fully healthy (first deploy, scale-out)
#
# Exit 0  : refresh Successful (or none was needed) and the group is at full health
# Exit 1  : Failed / Cancelled / RollbackSuccessful / RollbackFailed / timeout
#
# The refresh itself is health-gated by the ALB and rolls back automatically when the
# deployment-guard alarms (5xx rate, p99 latency) fire - see modules/compute.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

asg="${1:?usage: wait-instance-refresh.sh <asg-name> [--since <epoch>] [--timeout <seconds>]}"
shift
since=0
timeout=1800
capacity_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --since) since="$2"; shift 2 ;;
    --timeout) timeout="$2"; shift 2 ;;
    --capacity-only) capacity_only=1; shift ;;
    *) die "unknown argument $1" 2 ;;
  esac
done

begin="$(date +%s)"
log "waiting for instance refresh of $asg (since epoch $since, timeout ${timeout}s)"

while true; do
  now="$(date +%s)"
  [ $((now - begin)) -lt "$timeout" ] || die "timed out after ${timeout}s waiting for $asg"

  refresh="$(aws autoscaling describe-instance-refreshes --auto-scaling-group-name "$asg" --max-records 1 \
    --query 'InstanceRefreshes[0]' --output json)"
  status="$(jq -r '.Status // "None"' <<<"$refresh")"
  started="$(jq -r '.StartTime // empty' <<<"$refresh")"
  started_epoch=0
  [ -n "$started" ] && started_epoch="$(date -u -d "$started" +%s)"

  if [ "$status" = "None" ] || [ "$started_epoch" -lt "$since" ]; then
    # No refresh has started for this deployment (yet). Give Terraform / AWS a moment,
    # then accept that none was needed (same launch template version redeployed).
    if [ "$capacity_only" = 1 ] || [ $((now - begin)) -gt 150 ]; then
      log "no instance refresh was triggered by this deployment"
      break
    fi
    sleep 10
    continue
  fi

  pct="$(jq -r '.PercentageComplete // 0' <<<"$refresh")"
  reason="$(jq -r '.StatusReason // ""' <<<"$refresh")"
  log "refresh status=$status progress=${pct}% ${reason}"
  case "$status" in
    Successful) break ;;
    Pending | InProgress | Cancelling | RollbackInProgress) sleep 20 ;;
    *) die "instance refresh ended as $status: $reason" ;;
  esac
done

# Final check: the group reaches (at least) its desired capacity, every instance InService + Healthy.
# (Also covers a 0 -> N scale-out on the very first deployment, where no refresh exists.)
while true; do
  desired="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$asg" \
    --query 'AutoScalingGroups[0].DesiredCapacity' --output text)"
  healthy="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$asg" \
    --query "length(AutoScalingGroups[0].Instances[?LifecycleState=='InService' && HealthStatus=='Healthy'])" --output text)"
  log "capacity: $healthy healthy / $desired desired"
  [ "$healthy" -ge "$desired" ] && break
  [ $(($(date +%s) - begin)) -lt "$timeout" ] || die "group did not reach full health within ${timeout}s"
  sleep 15
done

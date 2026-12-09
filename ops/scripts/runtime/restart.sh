#!/usr/bin/env bash
# Rolling restart of the application tier with the SAME release: every node is replaced
# by a fresh instance (immutable infrastructure - we never restart services by hand over SSH),
# one batch at a time, health-gated by the load balancer. Zero downtime.
#
#   ops/scripts/runtime/restart.sh <env>
#
# Typical uses: pick up a rotated secret (e.g. JWT, DB password), clear a memory-leak
# suspect, or recycle after an AWS maintenance notice.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

env="${1:?usage: restart.sh <env>}"
require_env "$env"
asg="$(asg_app "$env")"
since="$(date +%s)"

log "starting rolling replacement of $asg"
aws autoscaling start-instance-refresh --auto-scaling-group-name "$asg" \
  --preferences '{"MinHealthyPercentage":100,"MaxHealthyPercentage":200,"InstanceWarmup":120,"SkipMatching":false}' >/dev/null
"$HERE/../ci/wait-instance-refresh.sh" "$asg" --since "$since" --timeout 2400
log "restart complete"

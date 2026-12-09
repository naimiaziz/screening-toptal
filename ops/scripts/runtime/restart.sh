#!/usr/bin/env bash
# Rolling restart of the API with the SAME release: every task is replaced by a fresh one
# (immutable infrastructure - nothing is restarted in place), launch-before-terminate,
# health-gated by the load balancer. Zero downtime.
#
#   ops/scripts/runtime/restart.sh <env>
#
# Typical uses: pick up a rotated secret (JWT, DB password - injected at task start),
# clear a memory-leak suspect, or recycle after an AWS maintenance notice.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

env="${1:?usage: restart.sh <env>}"
require_env "$env"

log "starting a rolling replacement of $(ecs_service "$env")"
aws ecs update-service --cluster "$(ecs_cluster "$env")" --service "$(ecs_service "$env")" --force-new-deployment >/dev/null
sleep 5
"$HERE/../ci/wait-ecs-deployment.sh" "$env" --timeout 2400
log "restart complete"

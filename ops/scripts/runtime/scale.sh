#!/usr/bin/env bash
# Manually scale the API service. Application Auto Scaling (CPU + requests-per-task target
# tracking) handles normal load; use this for planned events or incident response.
#
#   ops/scripts/runtime/scale.sh <env> <desired> [--min N] [--max N] [--yes]
#
# Examples
#   scale.sh production 8                  # desired=8 (must be within min..max)
#   scale.sh production 14 --max 20 --yes  # raise the ceiling first, then scale out
#
# A change of --min/--max is a runtime override only: the next deployment resets it to
# api_min_tasks / api_max_tasks in infra/terraform/cluster/config/*.yaml. For a permanent change edit the code.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: scale.sh <env> <desired> [--min N] [--max N] [--yes]}"
desired="${2:?usage: scale.sh <env> <desired> [--min N] [--max N] [--yes]}"
shift 2
require_env "$env"
[[ "$desired" =~ ^[0-9]+$ ]] || die "desired must be a number" 2

min=""
max=""
yes=0
while [ $# -gt 0 ]; do
  case "$1" in
    --min) min="$2"; shift ;;
    --max) max="$2"; shift ;;
    --yes) yes=1 ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

cluster="$(ecs_cluster "$env")"
service="$(ecs_service "$env")"
resource="service/$cluster/$service"
cur="$(aws application-autoscaling describe-scalable-targets --service-namespace ecs --resource-ids "$resource" --output json |
  jq '.ScalableTargets[0]')"
[ "$cur" != null ] || die "no scalable target for $resource - is the service deployed?"
cur_min="$(jq .MinCapacity <<<"$cur")"
cur_max="$(jq .MaxCapacity <<<"$cur")"
cur_des="$(aws ecs describe-services --cluster "$cluster" --services "$service" --query 'services[0].desiredCount' --output text)"
new_min="${min:-$cur_min}"
new_max="${max:-$cur_max}"
[ "$new_min" -le "$desired" ] && [ "$desired" -le "$new_max" ] ||
  die "desired=$desired is outside min=$new_min..max=$new_max (pass --min/--max to override)" 2

log "$service: min/desired/max $cur_min/$cur_des/$cur_max -> $new_min/$desired/$new_max"
if [ "$env" = production ] && [ "$yes" != 1 ] && [ "$desired" -lt "$cur_des" ]; then
  die "scaling production IN requires --yes" 2
fi

aws application-autoscaling register-scalable-target --service-namespace ecs --resource-id "$resource" \
  --scalable-dimension ecs:service:DesiredCount --min-capacity "$new_min" --max-capacity "$new_max"
aws ecs update-service --cluster "$cluster" --service "$service" --desired-count "$desired" >/dev/null
"$HERE/../ci/wait-ecs-deployment.sh" "$env" --timeout 900
log "scaled"

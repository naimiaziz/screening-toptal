#!/usr/bin/env bash
# Manually scale the application tier. Auto Scaling (CPU + requests-per-target target
# tracking) handles normal load; use this for planned events or incident response.
#
#   ops/scripts/runtime/scale.sh <env> <desired> [--min N] [--max N] [--yes]
#
# Examples
#   scale.sh production 8                  # desired=8 (must be within the group's min..max)
#   scale.sh production 14 --max 20 --yes  # raise the ceiling first, then scale out
#
# A change of --min/--max is a runtime override only: the next `tofu apply` resets it to
# the values in envs/<env>/main.tf. For a permanent change edit the code and deploy.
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

asg="$(asg_app "$env")"
cur="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$asg" --output json | jq '.AutoScalingGroups[0]')"
cur_min="$(jq .MinSize <<<"$cur")"
cur_max="$(jq .MaxSize <<<"$cur")"
cur_des="$(jq .DesiredCapacity <<<"$cur")"
new_min="${min:-$cur_min}"
new_max="${max:-$cur_max}"
[ "$new_min" -le "$desired" ] && [ "$desired" -le "$new_max" ] ||
  die "desired=$desired is outside min=$new_min..max=$new_max (pass --min/--max to override)" 2

log "$asg: min/desired/max $cur_min/$cur_des/$cur_max -> $new_min/$desired/$new_max"
if [ "$env" = production ] && [ "$yes" != 1 ] && [ "$desired" -lt "$cur_des" ]; then
  die "scaling production IN requires --yes" 2
fi

aws autoscaling update-auto-scaling-group --auto-scaling-group-name "$asg" \
  --min-size "$new_min" --max-size "$new_max" --desired-capacity "$desired"
"$HERE/../ci/wait-instance-refresh.sh" "$asg" --capacity-only --timeout 900
log "scaled"

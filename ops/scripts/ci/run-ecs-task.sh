#!/usr/bin/env bash
# Run a one-off ECS task from a tools task definition, wait for it, print its log and
# exit with the container's exit code. Used for database migrations (deploy.sh) and
# for on-demand jobs (ops/scripts/runtime/run-job.sh).
#
#   ops/scripts/ci/run-ecs-task.sh <env> <family> [--command "<cmd> [args...]"] [--timeout <seconds>]
#
# The latest ACTIVE revision of <family> is used, i.e. the image of the release the
# service stack was last applied with.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: run-ecs-task.sh <env> <family> [--command '...'] [--timeout s]}"
family="${2:?usage: run-ecs-task.sh <env> <family> [--command '...'] [--timeout s]}"
shift 2
require_env "$env"
command=""
timeout=3600
while [ $# -gt 0 ]; do
  case "$1" in
    --command) command="$2"; shift ;;
    --timeout) timeout="$2"; shift ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

cluster="$(ecs_cluster "$env")"
network="$(ssm_value "/conduit/$env/ecs/tools-network")"
[ -n "$network" ] || die "no /conduit/$env/ecs/tools-network parameter - is the platform stack applied?"

args=(--cluster "$cluster" --task-definition "$family" --launch-type FARGATE
  --network-configuration "$network" --started-by "ops-${USER:-ci}" --count 1)
if [ -n "$command" ]; then
  args+=(--overrides "$(jq -nc --arg c "$command" '{containerOverrides: [{name: "tools", command: ($c | split(" ") | map(select(. != "")))}]}')")
fi

out="$(aws ecs run-task "${args[@]}" --output json)"
task="$(jq -r '.tasks[0].taskArn // empty' <<<"$out")"
[ -n "$task" ] || die "could not start $family: $(jq -c '.failures' <<<"$out")"
task_id="${task##*/}"
log "started $family${command:+ ($command)}: task $task_id"

deadline=$(($(date +%s) + timeout))
while :; do
  desc="$(aws ecs describe-tasks --cluster "$cluster" --tasks "$task" --output json)"
  status="$(jq -r '.tasks[0].lastStatus' <<<"$desc")"
  [ "$status" = STOPPED ] && break
  [ "$(date +%s)" -lt "$deadline" ] || {
    aws ecs stop-task --cluster "$cluster" --task "$task" --reason "timeout after ${timeout}s" >/dev/null || true
    die "task $task_id did not finish within ${timeout}s (stopped it)"
  }
  sleep 10
done

exit_code="$(jq -r '.tasks[0].containers[0].exitCode // empty' <<<"$desc")"
reason="$(jq -r '.tasks[0].stoppedReason // ""' <<<"$desc")"

# awslogs stream name: <prefix>/<container>/<task-id>
group="$(log_group "$env" ops)"
log "--- log of task $task_id ($group) ---"
aws logs get-log-events --log-group-name "$group" --log-stream-name "tools/tools/$task_id" \
  --start-from-head --limit 500 --query 'events[].message' --output text 2>/dev/null | tr '\t' '\n' || true
log "--- end of log ---"

if [ "$exit_code" = 0 ]; then
  log "$family task $task_id succeeded"
  exit 0
fi
die "$family task $task_id failed (exit code ${exit_code:-none}; $reason)"

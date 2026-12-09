#!/usr/bin/env bash
# Run database migrations for a release on the environment's ops node, through
# SSM Run Command (no SSH, no bastion, no database port exposed to CI).
#
#   ops/scripts/ci/run-migrations-remote.sh <env> <release-sha> [--status]
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: run-migrations-remote.sh <env> <release-sha> [--status]}"
sha="${2:?usage: run-migrations-remote.sh <env> <release-sha> [--status]}"
extra="${3:-}"
require_env "$env"

instance=""
for _ in $(seq 1 60); do
  instance="$(aws ec2 describe-instances \
    --filters "Name=tag:Environment,Values=$env" "Name=tag:Role,Values=ops" "Name=instance-state-name,Values=running" \
    --query 'Reservations[].Instances[].InstanceId | [0]' --output text)"
  if [ -n "$instance" ] && [ "$instance" != "None" ]; then
    ping="$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$instance" \
      --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null || true)"
    [ "$ping" = "Online" ] && break
  fi
  log "waiting for the ops node to be online in SSM..."
  sleep 15
  instance=""
done
[ -n "$instance" ] || die "ops node for $env never became reachable through SSM"

log "running conduit-migrate $sha $extra on $instance"
cmd_id="$(aws ssm send-command --instance-ids "$instance" --document-name AWS-RunShellScript \
  --comment "conduit-migrate $sha" --timeout-seconds 900 \
  --parameters "commands=[\"/usr/local/bin/conduit-migrate $sha $extra\"]" \
  --query Command.CommandId --output text)"

status="InProgress"
while [ "$status" = "InProgress" ] || [ "$status" = "Pending" ] || [ "$status" = "Delayed" ]; do
  sleep 5
  inv="$(aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$instance" --output json 2>/dev/null || echo '{"Status":"Pending"}')"
  status="$(jq -r .Status <<<"$inv")"
done

jq -r '.StandardOutputContent' <<<"$inv"
jq -r '.StandardErrorContent' <<<"$inv" >&2
[ "$status" = "Success" ] || die "migration command finished as $status"
log "migrations ok"

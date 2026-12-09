#!/usr/bin/env bash
# Wait for the API service's current ECS deployment to finish, and fail if ECS gave up
# on it (circuit breaker or guard alarm -> automatic rollback).
#
#   ops/scripts/ci/wait-ecs-deployment.sh <env> [--task-definition <arn>] [--timeout <seconds>]
#
# --task-definition: the revision that must end up serving; if ECS rolled back to an
#                    older one, this is a failure even though the service is stable.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: wait-ecs-deployment.sh <env> [--task-definition arn] [--timeout s]}"
shift
require_env "$env"
expected=""
timeout=1800
while [ $# -gt 0 ]; do
  case "$1" in
    --task-definition) expected="$2"; shift ;;
    --timeout) timeout="$2"; shift ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

cluster="$(ecs_cluster "$env")"
service="$(ecs_service "$env")"
deadline=$(($(date +%s) + timeout))
last=""

show_events() {
  aws ecs describe-services --cluster "$cluster" --services "$service" --output json |
    jq -r '.services[0].events[:8][] | "  \(.createdAt)  \(.message)"' >&2 || true
}

while :; do
  svc="$(aws ecs describe-services --cluster "$cluster" --services "$service" --output json | jq '.services[0]')"
  [ "$(jq -r '.status // "MISSING"' <<<"$svc")" = ACTIVE ] || die "service $service is not active"
  primary="$(jq '.deployments[] | select(.status == "PRIMARY")' <<<"$svc")"
  state="$(jq -r '.rolloutState // "UNKNOWN"' <<<"$primary")"
  td="$(jq -r '.taskDefinition' <<<"$primary")"
  running="$(jq -r '.runningCount' <<<"$primary")"
  desired="$(jq -r '.desiredCount' <<<"$primary")"
  others="$(jq '[.deployments[] | select(.status != "PRIMARY")] | length' <<<"$svc")"

  line="rollout=$state running=$running/$desired older-deployments=$others task-definition=${td##*/}"
  [ "$line" != "$last" ] && log "$line"
  last="$line"

  if [ -n "$expected" ] && [ "$td" != "$expected" ]; then
    show_events
    die "ECS rolled the service back to ${td##*/} (expected ${expected##*/})"
  fi
  case "$state" in
    FAILED)
      show_events
      die "deployment failed: $(jq -r '.rolloutStateReason // "no reason given"' <<<"$primary")"
      ;;
    COMPLETED)
      if [ "$others" = 0 ] && [ "$running" = "$desired" ]; then
        log "deployment complete: $running task(s) on ${td##*/}"
        exit 0
      fi
      ;;
  esac
  if [ "$(date +%s)" -ge "$deadline" ]; then
    show_events
    die "deployment did not finish within ${timeout}s"
  fi
  sleep 15
done

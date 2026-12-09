#!/usr/bin/env bash
# Plan, apply or destroy the infrastructure of one environment (no release involved).
#
#   ops/scripts/runtime/infra.sh <staging|production> <plan|apply|destroy> [--yes]
#
#   plan     show what the platform stack would change
#   apply    create/update the platform stack only (network, RDS, ALB, cluster, CDN...).
#            The app is NOT running afterwards: deploy a release with
#            ops/scripts/deploy/deploy.sh <env> <sha> (images stay in ECR across destroys).
#   destroy  remove the service stack, then the platform stack. Bootstrap (state bucket,
#            ECR, roles) is kept. Production is refused unless ALLOW_PRODUCTION_DESTROY=yes
#            (and its deletion protection must be lifted in config/prod.yml first).
#   --yes    no interactive confirmation (CI)
#
# Exit codes: 0 ok (plan: no changes or changes shown), 1 failure, 2 usage.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

env="${1:-}"
action="${2:-}"
require_env "$env"
case "$action" in plan | apply | destroy) ;; *) die "action must be plan, apply or destroy" 2 ;; esac
auto=()
[ "${3:-}" = "--yes" ] && auto=(-auto-approve)

if [ "$action" = destroy ] && [ "$env" = production ] && [ "${ALLOW_PRODUCTION_DESTROY:-}" != yes ]; then
  die "refusing to destroy production (set ALLOW_PRODUCTION_DESTROY=yes if you really mean it)" 2
fi

TF="$(tf_bin)"
bucket="$(state_bucket)"
PLATFORM_DIR="$REPO_ROOT/infra/terraform/platform"
SERVICE_DIR="$REPO_ROOT/infra/terraform/service"
unset TF_WORKSPACE # selected explicitly below

region_args=(-input=false -var "region=$AWS_REGION")
[ -n "${AWS_DR_REGION:-}" ] && region_args+=(-var "dr_region=$AWS_DR_REGION")

init() { # dir
  (cd "$1" && "$TF" init -input=false -reconfigure -backend-config="bucket=$bucket" \
    -backend-config=backend.hcl -backend-config="region=$AWS_REGION" >/dev/null)
}
# Selects the workspace; with "create" it is created when missing. Returns 1 if absent.
select_ws() { # dir [create]
  if [ "${2:-}" = create ]; then
    (cd "$1" && "$TF" workspace select -or-create "$env" >/dev/null)
  else
    (cd "$1" && "$TF" workspace select "$env" >/dev/null 2>&1)
  fi
}
has_resources() { # dir
  [ -n "$(cd "$1" && "$TF" state list 2>/dev/null | head -1)" ]
}

log "$action $env (state bucket $bucket, region $AWS_REGION)"

case "$action" in
  plan)
    init "$PLATFORM_DIR"
    select_ws "$PLATFORM_DIR" create
    (cd "$PLATFORM_DIR" && "$TF" plan "${region_args[@]}")
    ;;

  apply)
    init "$PLATFORM_DIR"
    select_ws "$PLATFORM_DIR" create
    (cd "$PLATFORM_DIR" && "$TF" apply "${auto[@]}" "${region_args[@]}")
    log "platform ready: $(cd "$PLATFORM_DIR" && "$TF" output -raw site_url)"
    log "next: ops/scripts/deploy/deploy.sh $env <sha> && ops/scripts/deploy/frontend-release.sh $env <sha>"
    ;;

  destroy)
    # 1. service stack first: it reads the platform state and runs on the platform.
    init "$SERVICE_DIR"
    if select_ws "$SERVICE_DIR" && has_resources "$SERVICE_DIR"; then
      log "destroying the service stack (ECS service, task definitions, schedules)"
      # Required inputs are irrelevant for a destroy; placeholders satisfy validation.
      dummy="destroy@sha256:$(printf '0%.0s' $(seq 1 64))"
      (cd "$SERVICE_DIR" && "$TF" destroy "${auto[@]}" -input=false -var "region=$AWS_REGION" \
        -var "state_bucket=$bucket" -var "release_sha=destroy" \
        -var "api_image=$dummy" -var "tools_image=$dummy")
    else
      log "service stack: nothing deployed"
    fi

    # 2. platform stack.
    init "$PLATFORM_DIR"
    if select_ws "$PLATFORM_DIR" && has_resources "$PLATFORM_DIR"; then
      log "destroying the platform stack (takes ~10-15 min: CloudFront, RDS, NAT)"
      (cd "$PLATFORM_DIR" && "$TF" destroy "${auto[@]}" "${region_args[@]}")
    else
      log "platform stack: nothing deployed"
    fi
    log "$env destroyed; bootstrap (state, ECR images, roles) kept"
    ;;
esac

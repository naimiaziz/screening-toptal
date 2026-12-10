#!/usr/bin/env bash
# Plan, apply or destroy the infrastructure layers of one environment (no release involved).
#
#   ops/scripts/runtime/infra.sh <staging|production> <plan|apply|destroy> [--yes] [--layer <name>]
#
# Layers (infra/terraform/<layer>, own state each), in apply order:
#   foundation -> network -> database -> cluster -> entrypoint -> operations   (+ service on top)
#
#   plan     plan every layer in order; stops at the first layer whose lower layers are not
#            applied yet (its inputs do not exist, so it cannot be planned)
#   apply    apply every layer in order. The app is NOT running afterwards: deploy a release
#            with ops/scripts/deploy/deploy.sh <env> <sha> (images stay in ECR across destroys).
#   destroy  destroy service, then the layers in reverse order. Bootstrap (state bucket, ECR,
#            roles) is kept. Production is refused unless ALLOW_PRODUCTION_DESTROY=yes
#            (and its deletion protection must be lifted in database/config/prod.yml first).
#   --yes            no interactive confirmation (CI)
#   --layer <name>   only this layer (one of the six, or "service" for destroy)
#
# Exit codes: 0 ok, 1 failure, 2 usage.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:-}"
action="${2:-}"
require_env "$env"
case "$action" in plan | apply | destroy) ;; *) die "action must be plan, apply or destroy" 2 ;; esac
shift 2
auto=()
only=""
while [ $# -gt 0 ]; do
  case "$1" in
    --yes) auto=(-auto-approve) ;;
    --layer)
      only="${2:-}"
      shift
      ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

if [ "$action" = destroy ] && [ "$env" = production ] && [ "${ALLOW_PRODUCTION_DESTROY:-}" != yes ]; then
  die "refusing to destroy production (set ALLOW_PRODUCTION_DESTROY=yes if you really mean it)" 2
fi

layers=("${PLATFORM_LAYERS[@]}")
if [ -n "$only" ]; then
  case " ${PLATFORM_LAYERS[*]} service " in *" $only "*) ;; *) die "unknown layer '$only'" 2 ;; esac
  [ "$only" = service ] && [ "$action" != destroy ] &&
    die "the service stack is applied by deploy.sh (it needs a release); only destroy is supported here" 2
  layers=("$only")
fi

args=(-input=false -var "region=$AWS_REGION")
[ -n "${AWS_DR_REGION:-}" ] && args+=(-var "dr_region=$AWS_DR_REGION")

log "$action $env: ${layers[*]} (state bucket $(state_bucket), region $AWS_REGION)"

case "$action" in
  plan)
    for layer in "${layers[@]}"; do
      for lower in "${PLATFORM_LAYERS[@]}"; do
        [ "$lower" = "$layer" ] && break
        if ! layer_deployed "$env" "$lower"; then
          log "$layer: not planned - layer '$lower' is not applied yet (apply the layers in order)"
          exit 0
        fi
      done
      log "== plan $layer"
      tf_use "$layer" "$env" create
      tf_in "$layer" plan "${args[@]}"
    done
    ;;

  apply)
    for layer in "${layers[@]}"; do
      log "== apply $layer"
      tf_use "$layer" "$env" create
      tf_in "$layer" apply ${auto[@]+"${auto[@]}"} "${args[@]}" || die "apply of layer '$layer' failed"
    done
    # informational only: the site URL, when this run applied the entrypoint layer
    if [ -z "$only" ] || [ "$only" = entrypoint ]; then
      url="$(tf_in entrypoint output -raw site_url 2>/dev/null || true)"
      [ -n "$url" ] && log "site: $url"
    fi
    log "done. Deploy the app with Actions > Deploy (a vX.Y.Z tag) or a branch push (staging)"
    ;;

  destroy)
    # top first: the service stack runs on the cluster layer
    if [ -z "$only" ] || [ "$only" = service ]; then
      if tf_use service "$env" && [ -n "$(tf_in service state list 2>/dev/null | head -1)" ]; then
        log "== destroy service (ECS service, task definitions, schedules)"
        # required inputs are irrelevant for a destroy; placeholders satisfy validation
        dummy="destroy@sha256:$(printf '0%.0s' $(seq 1 64))"
        tf_in service destroy ${auto[@]+"${auto[@]}"} -input=false -var "region=$AWS_REGION" \
          -var "release_sha=destroy" -var "api_image=$dummy" -var "tools_image=$dummy"
      else
        log "service: nothing deployed"
      fi
      [ "$only" = service ] && exit 0
    fi
    # one layer only: everything built on it must be gone first
    if [ -n "$only" ]; then
      above=0
      for l in "${PLATFORM_LAYERS[@]}" service; do
        if [ "$above" = 1 ] && layer_deployed "$env" "$l"; then
          die "layer '$l' is still deployed on top of '$only': destroy it first (or destroy everything)" 2
        fi
        [ "$l" = "$only" ] && above=1
      done
    fi
    # layers in reverse order
    for ((i = ${#layers[@]} - 1; i >= 0; i--)); do
      layer="${layers[$i]}"
      if tf_use "$layer" "$env" && [ -n "$(tf_in "$layer" state list 2>/dev/null | head -1)" ]; then
        log "== destroy $layer"
        tf_in "$layer" destroy ${auto[@]+"${auto[@]}"} "${args[@]}" || die "destroy of layer '$layer' failed"
      else
        log "$layer: nothing deployed"
      fi
    done
    log "$env destroyed; bootstrap (state, ECR images, roles) kept"
    ;;
esac

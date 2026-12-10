#!/usr/bin/env bash
# Read-only Terraform plan of one stack in one environment (used by .github/workflows/terraform.yml).
#
#   ops/scripts/ci/tf-plan.sh <layer|service> <staging|production> [output-file]
#   layers: foundation network database cluster entrypoint operations
#
# Never locks or writes state, never creates a workspace (the plan role is read-only):
#   - a lower layer not applied  -> "not plannable yet", exit 0 (its inputs do not exist)
#   - workspace not created yet  -> plan from empty state is impossible read-only: "not deployed", exit 0
#   - service with no release    -> "not deployed", exit 0 (it needs image digests to plan)
# Exit codes: 0 no changes / nothing to plan, 2 changes present, 1 error.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

usage="usage: tf-plan.sh <layer|service> <env> [output-file]"
stack="${1:?$usage}"
env="${2:?$usage}"
out="${3:-/dev/stdout}"
require_env "$env"
case " ${PLATFORM_LAYERS[*]} service " in *" $stack "*) ;; *) die "unknown stack '$stack'" 2 ;; esac
need jq

bucket="$(state_bucket)"
param() { aws ssm get-parameter --name "/conduit/$env/release/$1" --query Parameter.Value --output text 2>/dev/null || true; }

# lower layers must exist: their outputs are this stack's inputs
lower=("${PLATFORM_LAYERS[@]}")
for l in "${lower[@]}"; do
  [ "$l" = "$stack" ] && break
  if ! layer_deployed "$env" "$l"; then
    echo "$stack/$env: not plannable yet - lower layer '$l' is not applied" | tee "$out"
    exit 0
  fi
done

if ! tf_use "$stack" "$env"; then
  echo "$stack/$env: workspace not created yet - not deployed, nothing to plan" | tee "$out"
  exit 0
fi

args=(plan -input=false -lock=false -no-color -detailed-exitcode -var "region=$AWS_REGION")
if [ "$stack" != service ]; then
  [ -n "${AWS_DR_REGION:-}" ] && args+=(-var "dr_region=$AWS_DR_REGION")
else
  api="$(param api-image)"
  if [ -z "$api" ] || [ "$api" = None ]; then
    echo "service/$env: no release deployed yet - nothing to plan" | tee "$out"
    exit 0
  fi
  # plan the code change against the release that is running now
  args+=(-var "state_bucket=$bucket" -var "api_image=$api" -var "tools_image=$(param tools-image)"
    -var "release_sha=$(param current)")
fi

rc=0
tmp="$(mktemp)"
tf_in "$stack" "${args[@]}" >"$tmp" 2>&1 || rc=$?
cat "$tmp" >"$out"
rm -f "$tmp"
case "$rc" in
  0) log "$stack/$env: no changes" ;;
  2) log "$stack/$env: changes present" ;;
  *) log "$stack/$env: plan failed" ;;
esac
exit "$rc"

#!/usr/bin/env bash
# Deploy one release to one environment: the single entry point used by CI and by humans.
#
#   ops/scripts/deploy/deploy.sh <staging|production> <git-sha> [options]
#
#   --skip-platform      do not apply the platform stack; release only
#   --skip-snapshot      do not take a pre-deploy RDS snapshot (default: yes for production)
#   --skip-migrate       do not run database migrations
#   --no-auto-rollback   leave a failed rollout in place for inspection
#   --plan-only          show the Terraform plans (platform + service) and stop
#
# Two Terraform stacks, one workspace per environment (<env> = workspace name; values
# come from infra/terraform/config/common.yaml + staging.yml | prod.yml):
#   platform  infra/terraform/platform   network, database, ALB, cluster, monitoring, backups
#   service   infra/terraform/service    task definitions, ECS service, schedules (per release)
#
# What happens (all steps are idempotent, so a failed run can simply be re-run):
#   1. resolve the images built for <sha> (conduit/api, conduit/tools) to their digests
#   2. apply the platform stack (a no-op unless infrastructure code changed)
#   3. [production] manual RDS snapshot
#   4. migrate: apply the service stack with the NEW tools image (API unchanged), then run
#      the migration as a one-off ECS task and check its exit code. Migrations are
#      expand-only, so the running API keeps working on the new schema.
#      On the very first deployment the API service does not exist yet at this point.
#   5. apply the service stack with the new API image -> new task definition revision ->
#      ECS rolling deployment (100% healthy minimum, ALB health gated, circuit breaker and
#      5xx / p99 guard alarms roll it back automatically)
#   6. wait for the deployment, then smoke test the public URL; every sampled response
#      must come from the new release
#   7. on any failure: re-apply the previous release (unless --no-auto-rollback)
#
# Exit codes: 0 ok | 1 failed, rolled back (or nothing to roll back to) | 2 usage
#             3 failed AND rollback failed (page a human)
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq curl

env="${1:-}"
sha="${2:-}"
[ -n "$env" ] && [ -n "$sha" ] || die "usage: deploy.sh <staging|production> <git-sha> [options]" 2
shift 2
require_env "$env"

platform=1
snapshot=0
[ "$env" = production ] && snapshot=1
migrate=1
auto_rollback=1
plan_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-platform) platform=0 ;;
    --skip-snapshot) snapshot=0 ;;
    --skip-migrate) migrate=0 ;;
    --no-auto-rollback) auto_rollback=0 ;;
    --plan-only) plan_only=1 ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

TF="$(tf_bin)"
PLATFORM_DIR="$REPO_ROOT/infra/terraform/platform"
SERVICE_DIR="$REPO_ROOT/infra/terraform/service"
ssm_prefix="/conduit/$env/release"
start_epoch="$(date +%s)"
bucket="$(state_bucket)"

tfp() { (cd "$PLATFORM_DIR" && "$TF" "$@"); }
tfs() { (cd "$SERVICE_DIR" && "$TF" "$@"); }

# Region inputs come from AWS_REGION (common.sh) so one setting moves the whole stack;
# AWS_DR_REGION is optional and only matters when enable_dr_copy is true.
platform_args=(-input=false -var "region=$AWS_REGION")
[ -n "${AWS_DR_REGION:-}" ] && platform_args+=(-var "dr_region=$AWS_DR_REGION")
[ -n "${TF_EXTRA_VAR_FILE:-}" ] && platform_args+=(-var-file "$TF_EXTRA_VAR_FILE")
service_base_args=(-input=false -var "region=$AWS_REGION" -var "state_bucket=$bucket")

# ------------------------------------------------------------------ 1. inputs
new_api="$(image_for_release api "$sha")" ||
  die "no conduit/api image tagged $sha - run 'ops/scripts/ci/build-images.sh $sha --push' (or the pipeline's build job) first"
new_tools="$(image_for_release tools "$sha")" ||
  die "no conduit/tools image tagged $sha - run 'ops/scripts/ci/build-images.sh $sha --push' first"
prev_sha="$(ssm_value "$ssm_prefix/current")"
prev_api="$(ssm_value "$ssm_prefix/api-image")"
prev_tools="$(ssm_value "$ssm_prefix/tools-image")"
service_status="$(aws ecs describe-services --cluster "$(ecs_cluster "$env")" --services "$(ecs_service "$env")" \
  --query 'services[0].status' --output text 2>/dev/null || true)"
first=0
if [ "$service_status" != ACTIVE ] || [ -z "$prev_api" ]; then
  first=1
fi
log "deploying $sha to $env; currently running: ${prev_sha:-<nothing>}"
log "  api   $new_api"
log "  tools $new_tools"

service_apply() { # api-image tools-image release-sha api-enabled
  tfs apply -auto-approve "${service_base_args[@]}" \
    -var "api_image=$1" -var "tools_image=$2" -var "release_sha=$3" -var "api_enabled=$4"
}

# ------------------------------------------------------------------ 2. platform
log "initialising backends (workspace $env)"
unset TF_WORKSPACE # the workspace is selected explicitly below
for stack in tfp tfs; do
  "$stack" init -input=false -reconfigure -backend-config="bucket=$bucket" -backend-config=backend.hcl \
    -backend-config="region=$AWS_REGION" >/dev/null
  "$stack" workspace select -or-create "$env" >/dev/null
done

if [ "$plan_only" = 1 ]; then
  log "platform plan"
  tfp plan "${platform_args[@]}"
  log "service plan (state of the platform as currently applied)"
  tfs plan "${service_base_args[@]}" -var "api_image=$new_api" -var "tools_image=$new_tools" \
    -var "release_sha=$sha" -var "api_enabled=true"
  exit 0
fi

if [ "$platform" = 1 ]; then
  log "applying the platform stack"
  tfp apply -auto-approve "${platform_args[@]}" || die "platform apply failed (no release change was made)"
fi
site_url="$(tfp output -raw site_url)"
alb="$(tfp output -raw alb_dns_name 2>/dev/null || true)"
log "site: $site_url"

# ------------------------------------------------------------------ rollback
rollback() {
  if [ "$auto_rollback" != 1 ]; then
    log "auto-rollback disabled - leaving the failed rollout in place"
    return 1
  fi
  if [ -z "$prev_sha" ] || [ -z "$prev_api" ] || [ -z "$prev_tools" ] || [ "$prev_sha" = "$sha" ]; then
    log "no previous release to roll back to"
    return 1
  fi
  log "ROLLING BACK to $prev_sha"
  publish_metric Conduit/Deploy Rollbacks 1 "$env"
  service_apply "$prev_api" "$prev_tools" "$prev_sha" true || return 1
  "$HERE/../ci/wait-ecs-deployment.sh" "$env" --task-definition "$(tfs output -raw api_task_definition)" --timeout 1800 || return 1
  "$HERE/../ci/smoke-test.sh" "$site_url" --expect-version "$prev_sha" || return 1
  log "rollback to $prev_sha complete"
}

fail() {
  log "DEPLOYMENT FAILED: $*"
  if [ "$first" = 1 ]; then
    log "first deployment of $env: nothing to roll back to. Fix the cause and re-run this script."
    exit 1
  fi
  if rollback; then
    exit 1
  fi
  log "ROLLBACK DID NOT COMPLETE - manual intervention required (see RUNBOOK.md)"
  exit 3
}

# ------------------------------------------------------------------ 3. snapshot
if [ "$snapshot" = 1 ] && [ "$first" = 0 ]; then
  "$HERE/../backup/rds-snapshot.sh" "$env" "predeploy-${sha:0:12}" >/dev/null || die "pre-deploy snapshot failed"
fi

# ------------------------------------------------------------------ 4. migrate
if [ "$migrate" = 1 ]; then
  if [ "$first" = 1 ]; then
    log "first deployment: creating the task definitions without the API service"
    service_apply "$new_api" "$new_tools" "$sha" false || fail "service stack (tools) apply failed"
  else
    log "registering the new tools image (the API keeps running $prev_sha)"
    service_apply "$prev_api" "$new_tools" "$prev_sha" true || fail "service stack (tools) apply failed"
  fi
  "$HERE/../ci/run-ecs-task.sh" "$env" "$(tools_family "$env")" --timeout 1800 || fail "database migration failed"
elif [ "$first" = 1 ]; then
  die "the first deployment of $env needs the migration step (do not pass --skip-migrate)" 2
fi

# ------------------------------------------------------------------ 5./6. roll out
log "rolling out $sha"
service_apply "$new_api" "$new_tools" "$sha" true || fail "service stack apply failed"
"$HERE/../ci/wait-ecs-deployment.sh" "$env" --task-definition "$(tfs output -raw api_task_definition)" --timeout 2400 ||
  fail "rolling deployment failed"

smoke_args=("$site_url" --expect-version "$sha")
[ -n "$alb" ] && smoke_args+=(--alb-host "$alb")
"$HERE/../ci/smoke-test.sh" "${smoke_args[@]}" || fail "smoke test failed"

# ------------------------------------------------------------------ 7. bookkeeping
if [ -n "$prev_sha" ] && [ "$prev_sha" != "$sha" ]; then
  aws ssm put-parameter --name "$ssm_prefix/previous" --type String --overwrite --value "$prev_sha" >/dev/null || true
fi
publish_metric Conduit/Deploy Deployments 1 "$env"
log "release $sha is live on $env ($(($(date +%s) - start_epoch))s)"

#!/usr/bin/env bash
# Deploy one release to one environment: the single entry point used by CI and by humans.
#
#   ops/scripts/deploy/deploy.sh <staging|production> <git-sha> [options]
#
#   --skip-snapshot      do not take a pre-deploy RDS snapshot (default: yes for production)
#   --skip-migrate       do not run database migrations
#   --no-auto-rollback   leave a failed rollout in place for inspection
#   --plan-only          show the Terraform plan and stop
#
# What happens (all steps are idempotent, so a failed run can simply be re-run):
#   1. resolve the AMI baked for <sha> (tag Release=<sha>) and remember the current release
#   2. tofu init (S3 backend) for the environment
#   3. [first deployment only] create the platform with 0 app nodes, so the database
#      and ops node exist before any application node tries to start
#   4. [production] manual RDS snapshot
#   5. migrate the database through SSM on the ops node (expand-only, backward compatible)
#   6. tofu apply with the new AMI  -> new launch template version -> ASG instance refresh
#      (health-gated by the ALB, auto-rollback on 5xx / p99 alarms, see modules/compute)
#   7. wait for the rolling replacement, then smoke test the public URL; every sampled
#      response must come from the new release
#   8. on any failure: re-apply the previous release (unless --no-auto-rollback)
#
# Exit codes: 0 ok | 1 failed, rolled back | 2 usage | 3 failed AND rollback failed (page a human)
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

snapshot=0
[ "$env" = production ] && snapshot=1
migrate=1
auto_rollback=1
plan_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-snapshot) snapshot=0 ;;
    --skip-migrate) migrate=0 ;;
    --no-auto-rollback) auto_rollback=0 ;;
    --plan-only) plan_only=1 ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

TF="$(tf_bin)"
TF_DIR="$REPO_ROOT/infra/terraform/envs/$env"
ssm_prefix="/conduit/$env/release"
start_epoch="$(date +%s)"

# ------------------------------------------------------------------ 1. inputs
new_ami="$(ami_for_release "$sha")" || die "no AMI found for release $sha - did the 'bake' job run for this commit?"
prev_sha="$(ssm_value "$ssm_prefix/current")"
prev_ami="$(ssm_value "$ssm_prefix/ami")"
log "deploying $sha (ami $new_ami) to $env; currently running: ${prev_sha:-<nothing>} (ami ${prev_ami:-none})"

# Region inputs come from AWS_REGION (common.sh) so one setting moves the whole stack;
# AWS_DR_REGION is optional and only matters when enable_dr_copy is true.
region_args=(-var "region=$AWS_REGION")
[ -n "${AWS_DR_REGION:-}" ] && region_args+=(-var "dr_region=$AWS_DR_REGION")

tf_apply_args=("${region_args[@]}" -input=false -var "ami_id=$new_ami" -var "release_sha=$sha" -var "artifacts_bucket=$(artifacts_bucket)")
[ -n "${TF_EXTRA_VAR_FILE:-}" ] && tf_apply_args+=(-var-file "$TF_EXTRA_VAR_FILE")

tf() { (cd "$TF_DIR" && "$TF" "$@"); }

apply_release() { # ami sha [extra -var args...]
  local ami="$1" rel="$2"
  shift 2
  local args=("${region_args[@]}" -input=false -auto-approve -var "ami_id=$ami" -var "release_sha=$rel" -var "artifacts_bucket=$(artifacts_bucket)")
  [ -n "${TF_EXTRA_VAR_FILE:-}" ] && args+=(-var-file "$TF_EXTRA_VAR_FILE")
  tf apply "${args[@]}" "$@"
}

# ------------------------------------------------------------------ 2. init
log "initialising backend"
tf init -input=false -reconfigure -backend-config="bucket=$(state_bucket)" -backend-config=backend.hcl \
  -backend-config="region=$AWS_REGION" >/dev/null

if [ "$plan_only" = 1 ]; then
  tf plan "${tf_apply_args[@]}"
  exit 0
fi

# ------------------------------------------------------------------ rollback
rollback() {
  if [ "$auto_rollback" != 1 ]; then
    log "auto-rollback disabled - leaving the failed rollout in place"
    return 1
  fi
  if [ -z "$prev_sha" ] || [ -z "$prev_ami" ] || [ "$prev_sha" = "$sha" ]; then
    log "no previous release to roll back to"
    return 1
  fi
  log "ROLLING BACK to $prev_sha (ami $prev_ami)"
  publish_metric Conduit/Deploy Rollbacks 1 "$env"
  local since
  since="$(date +%s)"
  apply_release "$prev_ami" "$prev_sha" || return 1
  "$HERE/../ci/wait-instance-refresh.sh" "$(asg_app "$env")" --since "$since" --timeout 1800 || return 1
  "$HERE/../ci/smoke-test.sh" "$site_url" --expect-version "$prev_sha" || return 1
  log "rollback to $prev_sha complete"
}

fail() {
  log "DEPLOYMENT FAILED: $*"
  if rollback; then
    exit 1
  fi
  log "ROLLBACK DID NOT COMPLETE - manual intervention required (see RUNBOOK.md)"
  exit 3
}

# ------------------------------------------------------------------ 3. first deployment?
first=0
min_size="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$(asg_app "$env")" \
  --query 'AutoScalingGroups[0].MinSize' --output text 2>/dev/null || true)"
if [ -z "$min_size" ] || [ "$min_size" = "None" ] || [ "$min_size" = "0" ]; then
  first=1
  log "no running application tier detected -> first-deployment sequence"
  apply_release "$new_ami" "$sha" -var first_deploy=true || die "initial platform creation failed"
fi

site_url="$(tf output -raw site_url)"
log "site: $site_url"

# ------------------------------------------------------------------ 4. snapshot
if [ "$snapshot" = 1 ] && [ "$first" = 0 ]; then
  "$HERE/../backup/rds-snapshot.sh" "$env" "predeploy-${sha:0:12}" >/dev/null || die "pre-deploy snapshot failed"
fi

# ------------------------------------------------------------------ 5. migrate
if [ "$migrate" = 1 ]; then
  "$HERE/../ci/run-migrations-remote.sh" "$env" "$sha" || fail "database migration failed"
fi

# ------------------------------------------------------------------ 6./7. roll out
if [ "$first" = 1 ]; then
  apply_release "$new_ami" "$sha" -var first_deploy=false || fail "terraform apply failed"
  "$HERE/../ci/wait-instance-refresh.sh" "$(asg_app "$env")" --capacity-only --timeout 1800 || fail "application tier did not become healthy"
else
  apply_release "$new_ami" "$sha" || fail "terraform apply failed"
  "$HERE/../ci/wait-instance-refresh.sh" "$(asg_app "$env")" --since "$start_epoch" --timeout 2400 || fail "rolling replacement failed"
fi

# the ops node is replaced too (same AMI) - not on the request path, so only a warning if slow
"$HERE/../ci/wait-instance-refresh.sh" "$(asg_ops "$env")" --since "$start_epoch" --timeout 900 ||
  log "warning: ops node replacement did not finish cleanly - check 'status.sh $env'"

alb="$(tf output -raw alb_dns_name 2>/dev/null || true)"
smoke_args=("$site_url" --expect-version "$sha")
[ -n "$alb" ] && smoke_args+=(--alb-host "$alb")
"$HERE/../ci/smoke-test.sh" "${smoke_args[@]}" || fail "smoke test failed"

# ------------------------------------------------------------------ 8. bookkeeping
if [ -n "$prev_sha" ] && [ "$prev_sha" != "$sha" ]; then
  aws ssm put-parameter --name "$ssm_prefix/previous" --type String --overwrite --value "$prev_sha" >/dev/null || true
  aws ssm put-parameter --name "$ssm_prefix/previous-ami" --type String --overwrite --value "$prev_ami" >/dev/null || true
fi
publish_metric Conduit/Deploy Deployments 1 "$env"
log "release $sha is live on $env ($(($(date +%s) - start_epoch))s)"

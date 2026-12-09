#!/usr/bin/env bash
# Shared helpers for the CI / deploy / runtime scripts (run from CI or a laptop
# with AWS credentials - NOT the on-node scripts, which use backup/lib.sh).
# Sourced, never executed.
# shellcheck shell=bash

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export REPO_ROOT
export AWS_PAGER=""
AWS_REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-eu-north-1}}"
export AWS_REGION AWS_DEFAULT_REGION="$AWS_REGION"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() {
  log "ERROR: $*"
  exit "${2:-1}"
}

need() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "missing dependency: $c"
  done
}

require_env() {
  case "${1:-}" in
    staging | production) ;;
    *) die "environment must be 'staging' or 'production' (got '${1:-}')" 2 ;;
  esac
}

account_id() { aws sts get-caller-identity --query Account --output text; }

# Naming conventions shared with infra/terraform (modules/platform: name = conduit-<env>)
asg_app() { echo "conduit-$1-app"; }
asg_ops() { echo "conduit-$1-ops"; }
db_identifier() { echo "conduit-$1-pg"; }
log_group() { echo "/conduit/$1/$2"; }

state_bucket() { echo "conduit-tfstate-$(account_id)"; }
artifacts_bucket() { echo "conduit-artifacts-$(account_id)"; }

tf_bin() {
  command -v tofu 2>/dev/null || command -v terraform 2>/dev/null || die "need OpenTofu (tofu) or Terraform on PATH"
}

ssm_value() { # parameter-name -> value or empty
  aws ssm get-parameter --name "$1" --query Parameter.Value --output text 2>/dev/null || true
}

ami_for_release() { # sha
  local ami
  ami="$(aws ec2 describe-images --owners self \
    --filters "Name=tag:Project,Values=conduit" "Name=tag:Release,Values=$1" "Name=state,Values=available" \
    --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)"
  [ -n "$ami" ] && [ "$ami" != "None" ] || return 1
  echo "$ami"
}

publish_metric() { # namespace metric-name value environment
  aws cloudwatch put-metric-data --namespace "$1" --metric-name "$2" --value "$3" \
    --unit Count --dimensions "Environment=$4" >/dev/null || log "warning: could not publish metric $2"
}

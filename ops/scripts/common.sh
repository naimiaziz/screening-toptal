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
ecs_cluster() { echo "conduit-$1"; }
ecs_service() { echo "conduit-$1-api"; }
tools_family() { echo "conduit-$1-tools"; }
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

ecr_registry() { echo "$(account_id).dkr.ecr.$AWS_REGION.amazonaws.com"; }

# Image of a release, pinned by digest: <registry>/conduit/<name>@sha256:...
# Images are tagged with the git sha in immutable repositories (infra/terraform/bootstrap).
image_for_release() { # name(api|tools) sha
  local digest
  digest="$(aws ecr describe-images --repository-name "conduit/$1" --image-ids "imageTag=$2" \
    --query 'imageDetails[0].imageDigest' --output text 2>/dev/null)" || return 1
  [ -n "$digest" ] && [ "$digest" != "None" ] || return 1
  echo "$(ecr_registry)/conduit/$1@$digest"
}

# sha256sum (Linux) or shasum -a 256 (macOS); same output format.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

# Portable timestamp -> epoch seconds: ISO-8601 as printed by the AWS CLI
# (UTC, optional fraction, "Z" or "+00:00") or a plain epoch number.
to_epoch() {
  case "$1" in
    '' | *[!0-9.]*) ;;
    *) echo "${1%.*}"; return ;;
  esac
  jq -rn --arg d "$1" '$d | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601'
}

# Portable "N units ago" in ISO-8601 UTC (GNU date on Linux/CI, BSD date on macOS).
iso_ago() { # amount unit(days|hours|minutes)
  if date -u -d "1 day ago" +%s >/dev/null 2>&1; then
    date -u -d "$1 $2 ago" +%FT%TZ
  else
    local flag
    case "$2" in days) flag=d ;; hours) flag=H ;; minutes) flag=M ;; *) die "iso_ago: bad unit $2" 2 ;; esac
    date -u -v-"$1$flag" +%FT%TZ
  fi
}

publish_metric() { # namespace metric-name value environment
  aws cloudwatch put-metric-data --namespace "$1" --metric-name "$2" --value "$3" \
    --unit Count --dimensions "Environment=$4" >/dev/null || log "warning: could not publish metric $2"
}

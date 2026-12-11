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

# Naming conventions shared with infra/terraform (modules/env: name = conduit-<env>)
ecs_cluster() { echo "conduit-$1"; }
ecs_service() { echo "conduit-$1-api"; }
tools_family() { echo "conduit-$1-tools"; }
db_identifier() { echo "conduit-$1-pg"; }
log_group() { echo "/conduit/$1/$2"; }

state_bucket() {
  [ -n "${_STATE_BUCKET:-}" ] || _STATE_BUCKET="conduit-tfstate-$(account_id)"
  echo "$_STATE_BUCKET"
}

# Platform layers (infra/terraform/<layer>), in apply order; destroy runs them in reverse.
# Each layer has its own state (envs/<env>/<layer>.tfstate) and reads the layers below it.
# The per-release "service" stack sits on top of them.
# shellcheck disable=SC2034  # used by the scripts that source this file
PLATFORM_LAYERS=(foundation network database cluster entrypoint operations)

tf_dir() { echo "$REPO_ROOT/infra/terraform/$1"; } # layer or "service"

# Initialise a stack's backend and select the environment's workspace.
# With "create" a missing workspace is created; without, returns 1 when it does not exist.
tf_use() { # stack env [create]
  local dir tf
  dir="$(tf_dir "$1")"
  tf="$(tf_bin)"
  (cd "$dir" && env -u TF_WORKSPACE "$tf" init -input=false -reconfigure -backend-config="bucket=$(state_bucket)" \
    -backend-config=backend.hcl -backend-config="region=$AWS_REGION" >/dev/null) || return 1
  if [ "${3:-}" = create ]; then
    (cd "$dir" && env -u TF_WORKSPACE "$tf" workspace select -or-create "$2" >/dev/null)
  else
    (cd "$dir" && env -u TF_WORKSPACE "$tf" workspace select "$2" >/dev/null 2>&1)
  fi
}

# Run tofu in a stack directory (after tf_use).
tf_in() { # stack args...
  local dir
  dir="$(tf_dir "$1")"
  shift
  (cd "$dir" && env -u TF_WORKSPACE "$(tf_bin)" "$@")
}

# True when <stack> has been applied in <env> (its state file has outputs).
layer_deployed() { # env stack
  aws s3 cp --only-show-errors "s3://$(state_bucket)/envs/$1/$2.tfstate" - 2>/dev/null |
    jq -e '(.outputs // {}) | length > 0' >/dev/null 2>&1
}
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

# Images carry two tags: the full commit sha (canonical, what releases record) and its
# 7-character short form (for humans). Accept either and return the full sha, so
# `deploy.sh staging a42a224` works. A full-length input is returned unchanged.
full_sha() { # sha | short-sha
  local full
  if [ "${#1}" -ge 40 ]; then
    echo "$1"
    return
  fi
  # one image can carry several commit tags (promoted releases): pick the one this short sha abbreviates
  # shellcheck disable=SC2016  # the backticks are a JMESPath literal, not shell
  full="$(aws ecr describe-images --repository-name conduit/api --image-ids "imageTag=$1" \
    --query "imageDetails[0].imageTags[?starts_with(@, '$1') && length(@) >= \`40\`] | [0]" \
    --output text 2>/dev/null || true)"
  if [ -n "$full" ] && [ "$full" != None ]; then echo "$full"; else echo "$1"; fi
}

# Git tree hash of a commit: identical code gives the identical tree, whatever the commit
# (a merge or squash commit on main has the tree of the tested branch head when that
# branch was up to date). Images are also tagged tree-<hash> so main can reuse them.
tree_of() { git -C "$REPO_ROOT" rev-parse --verify -q "$1^{tree}" 2>/dev/null; }

ecr_has_tag() { # repo tag
  aws ecr describe-images --repository-name "$1" --image-ids "imageTag=$2" >/dev/null 2>&1
}

# Add a tag to an existing image (same manifest, nothing rebuilt or re-uploaded).
ecr_add_tag() { # repo existing-tag new-tag
  local manifest
  ecr_has_tag "$1" "$3" && return 0
  manifest="$(aws ecr batch-get-image --repository-name "$1" --image-ids "imageTag=$2" \
    --query 'images[0].imageManifest' --output text)"
  aws ecr put-image --repository-name "$1" --image-tag "$3" --image-manifest "$manifest" >/dev/null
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

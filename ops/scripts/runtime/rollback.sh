#!/usr/bin/env bash
# Roll an environment back to the previous release (or any release whose images are still in ECR).
#
#   ops/scripts/runtime/rollback.sh <env> [release-sha]
#
# Without a sha the release recorded before the last successful deployment is used
# (SSM /conduit/<env>/release/previous). The database is NOT rolled back: migrations are
# expand-only, so the old code runs on the new schema. If data was damaged, use
# ops/scripts/backup/rds-pitr-restore.sh or conduit-db-restore instead (see RUNBOOK.md).
#
# The static frontend is rolled back by re-running the deploy-frontend step for that sha
# (the Actions "rollback" workflow does both).
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

env="${1:?usage: rollback.sh <env> [release-sha]}"
target="${2:-$(ssm_value "/conduit/$env/release/previous")}"
require_env "$env"
[ -n "$target" ] || die "no previous release recorded - pass the sha explicitly"
current="$(ssm_value "/conduit/$env/release/current")"
[ "$target" != "$current" ] || die "$target is already the current release" 2

log "rolling $env back: $current -> $target"
exec "$HERE/../deploy/deploy.sh" "$env" "$target" --skip-platform --skip-snapshot --skip-migrate --no-auto-rollback

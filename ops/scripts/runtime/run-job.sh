#!/usr/bin/env bash
# Run an operational job now, as a one-off ECS task from the running release's tools image.
# Output is printed and kept in the ops log group. No host access is involved.
#
#   ops/scripts/runtime/run-job.sh <env> backup                 daily pg_dump -> S3, now
#   ops/scripts/runtime/run-job.sh <env> verify                 restore the latest dump into a scratch DB and check it
#   ops/scripts/runtime/run-job.sh <env> migrate-status         show applied / pending migrations
#   ops/scripts/runtime/run-job.sh <env> restore [args...]      conduit-db-restore, e.g.
#                                                                 restore --from latest --target-db conduit_restored
#                                                                 restore --from latest --swap   (stop the API first!)
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"

env="${1:?usage: run-job.sh <env> backup|verify|migrate-status|restore [args...]}"
job="${2:?usage: run-job.sh <env> backup|verify|migrate-status|restore [args...]}"
shift 2
require_env "$env"

case "$job" in
  backup) cmd="conduit-db-backup" ;;
  verify) cmd="conduit-verify-backup" ;;
  migrate-status) cmd="conduit-migrate --status" ;;
  restore) cmd="conduit-db-restore $*" ;;
  *) die "unknown job '$job' (backup, verify, migrate-status, restore)" 2 ;;
esac

exec "$HERE/../ci/run-ecs-task.sh" "$env" "$(tools_family "$env")" --command "$cmd" --timeout 10800

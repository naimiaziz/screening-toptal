#!/usr/bin/env bash
# Stop an environment to save money (nights / weekends for staging): the application
# tier scales to zero and, optionally, the database is stopped. Data is preserved.
#
#   ops/scripts/runtime/stop.sh <env> [--stop-db] [--include-ops] [--yes]
#
#   --stop-db       also stop the RDS instance (single-AZ only; AWS restarts it after 7 days)
#   --include-ops   also stop the ops node (backups/migrations stop too - leave it on if in doubt)
#
# The previous capacity is saved in SSM (/conduit/<env>/runtime/saved-capacity) so that
# start.sh can put things back exactly as they were.
#
# Production is protected: it needs both ALLOW_PRODUCTION_STOP=yes in the environment AND --yes.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: stop.sh <env> [--stop-db] [--include-ops] [--yes]}"
shift
require_env "$env"
stop_db=0
include_ops=0
yes=0
while [ $# -gt 0 ]; do
  case "$1" in
    --stop-db) stop_db=1 ;;
    --include-ops) include_ops=1 ;;
    --yes) yes=1 ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

if [ "$env" = production ]; then
  [ "${ALLOW_PRODUCTION_STOP:-}" = yes ] && [ "$yes" = 1 ] ||
    die "refusing to stop production: set ALLOW_PRODUCTION_STOP=yes and pass --yes" 2
fi

save_and_zero() { # asg
  local asg="$1" cur
  cur="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$asg" --output json |
    jq -c '.AutoScalingGroups[0] | {min:.MinSize, desired:.DesiredCapacity, max:.MaxSize}')"
  if [ "$(jq .max <<<"$cur")" = 0 ]; then
    log "$asg is already stopped"
    return
  fi
  aws ssm put-parameter --name "/conduit/$env/runtime/saved-capacity-$asg" --type String --overwrite --value "$cur" >/dev/null
  log "$asg: saved $cur and scaling to zero"
  aws autoscaling update-auto-scaling-group --auto-scaling-group-name "$asg" --min-size 0 --max-size 0 --desired-capacity 0
}

save_and_zero "$(asg_app "$env")"
[ "$include_ops" = 1 ] && save_and_zero "$(asg_ops "$env")"

if [ "$stop_db" = 1 ]; then
  db="$(db_identifier "$env")"
  multi="$(aws rds describe-db-instances --db-instance-identifier "$db" --query 'DBInstances[0].MultiAZ' --output text)"
  [ "$multi" = False ] || die "$db is Multi-AZ and cannot be stopped" 2
  log "stopping database $db"
  aws rds stop-db-instance --db-instance-identifier "$db" >/dev/null
fi
log "stopped. Restart with: ops/scripts/runtime/start.sh $env"

#!/usr/bin/env bash
# Take a manual RDS snapshot (kept until deleted - outlives the 35-day automated
# backups) and wait until it is available.
#
#   ops/scripts/backup/rds-snapshot.sh <env> [label]
#
# Used automatically before every production deployment (label = predeploy-<sha>),
# and handy before risky manual operations.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

env="${1:?usage: rds-snapshot.sh <env> [label]}"
label="${2:-manual}"
require_env "$env"

db="$(db_identifier "$env")"
# snapshot identifiers: letters, digits, hyphens; must start with a letter
label="$(tr -c 'A-Za-z0-9-' '-' <<<"$label" | cut -c1-40)"
snap="$db-$label-$(date -u +%Y%m%d-%H%M%S)"

log "creating snapshot $snap"
aws rds create-db-snapshot --db-instance-identifier "$db" --db-snapshot-identifier "$snap" \
  --tags "Key=Project,Value=conduit" "Key=Environment,Value=$env" "Key=Purpose,Value=$label" >/dev/null
aws rds wait db-snapshot-available --db-snapshot-identifier "$snap"
log "snapshot $snap is available"
echo "$snap"

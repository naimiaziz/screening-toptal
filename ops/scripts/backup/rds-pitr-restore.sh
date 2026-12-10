#!/usr/bin/env bash
# Point-in-time restore of the RDS instance into a NEW instance (never in place), so the
# damaged database stays available for forensics and the swap is a conscious decision.
#
#   ops/scripts/backup/rds-pitr-restore.sh <env> --time 2026-12-08T09:41:00Z [--target-id <name>]
#   ops/scripts/backup/rds-pitr-restore.sh <env> --latest
#   ops/scripts/backup/rds-pitr-restore.sh <env> --snapshot <snapshot-id>
#
# After the restored instance is available, point the application at it (see RUNBOOK.md,
# "Restore the database"): either `conduit-db-restore --swap` for a logical restore, or
# repoint the Terraform `db` module / rename the instances. The new instance inherits the
# subnet group, security groups, parameter group, KMS key and Multi-AZ setting of the source.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: rds-pitr-restore.sh <env> (--time <iso8601> | --latest | --snapshot <id>) [--target-id <name>]}"
shift
require_env "$env"

when=""
latest=0
snapshot=""
target=""
while [ $# -gt 0 ]; do
  case "$1" in
    --time) when="$2"; shift ;;
    --latest) latest=1 ;;
    --snapshot) snapshot="$2"; shift ;;
    --target-id) target="$2"; shift ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done
[ -n "$when" ] || [ "$latest" = 1 ] || [ -n "$snapshot" ] || die "give --time, --latest or --snapshot" 2

src="$(db_identifier "$env")"
target="${target:-$src-restore-$(date -u +%Y%m%d-%H%M%S)}"

# the new instance must be reachable by the app exactly like the old one
read -r subnet_group parameter_group class multi kms < <(
  aws rds describe-db-instances --db-instance-identifier "$src" --output json |
    jq -r '.DBInstances[0] | [.DBSubnetGroup.DBSubnetGroupName, .DBParameterGroups[0].DBParameterGroupName, .DBInstanceClass, .MultiAZ, .KmsKeyId] | @tsv'
)
read -r -a sgs < <(aws rds describe-db-instances --db-instance-identifier "$src" --query 'DBInstances[0].VpcSecurityGroups[].VpcSecurityGroupId' --output text)

common=(--db-subnet-group-name "$subnet_group" --db-parameter-group-name "$parameter_group" --db-instance-class "$class"
  --no-publicly-accessible --copy-tags-to-snapshot --vpc-security-group-ids "${sgs[@]}"
  --tags "Key=Project,Value=conduit" "Key=Environment,Value=$env" "Key=Purpose,Value=restore")
[ "$multi" = true ] && common+=(--multi-az)

if [ -n "$snapshot" ]; then
  log "restoring snapshot $snapshot -> $target"
  aws rds restore-db-instance-from-db-snapshot --db-instance-identifier "$target" --db-snapshot-identifier "$snapshot" "${common[@]}" >/dev/null
elif [ "$latest" = 1 ]; then
  log "restoring latest restorable time of $src -> $target"
  aws rds restore-db-instance-to-point-in-time --source-db-instance-identifier "$src" --target-db-instance-identifier "$target" \
    --use-latest-restorable-time "${common[@]}" >/dev/null
else
  log "restoring $src as of $when -> $target"
  aws rds restore-db-instance-to-point-in-time --source-db-instance-identifier "$src" --target-db-instance-identifier "$target" \
    --restore-time "$when" "${common[@]}" >/dev/null
fi

log "waiting for $target (typically 10-30 minutes)"
aws rds wait db-instance-available --db-instance-identifier "$target"
endpoint="$(aws rds describe-db-instances --db-instance-identifier "$target" --query 'DBInstances[0].Endpoint.Address' --output text)"
log "restored instance is available: $endpoint (kms: ${kms:-n/a})"
echo "$target"

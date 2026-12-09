#!/usr/bin/env bash
# Show the state of every backup layer for an environment, and exit non-zero if the
# newest backup of any layer is older than expected. Suitable for a cron/CI audit.
#
#   ops/scripts/backup/backup-status.sh <env>
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: backup-status.sh <env>}"
require_env "$env"
rc=0
now="$(date +%s)"

age_h() { echo $(((now - $(date -u -d "$1" +%s)) / 3600)); }
verdict() { # label age-hours max-hours
  if [ "$2" -le "$3" ]; then
    printf '  OK    %-34s newest %sh ago (limit %sh)\n' "$1" "$2" "$3"
  else
    printf '  STALE %-34s newest %sh ago (limit %sh)\n' "$1" "$2" "$3"
    rc=1
  fi
}

echo "backup layers for $env"

# 1. RDS automated backups / PITR
latest="$(aws rds describe-db-instances --db-instance-identifier "$(db_identifier "$env")" --query 'DBInstances[0].LatestRestorableTime' --output text)"
if [ -n "$latest" ] && [ "$latest" != None ]; then
  verdict "RDS point-in-time (continuous)" "$(age_h "$latest")" 1
else
  echo "  MISSING RDS point-in-time"; rc=1
fi

# 2. AWS Backup daily plan
vault="conduit-$env-vault"
rp="$(aws backup list-recovery-points-by-backup-vault --backup-vault-name "$vault" --output json 2>/dev/null |
  jq -r '[.RecoveryPoints[] | select(.Status=="COMPLETED")] | sort_by(.CreationDate) | last | .CreationDate // empty' || true)"
if [ -n "$rp" ]; then
  verdict "AWS Backup vault $vault" "$(age_h "$(date -u -d "@${rp%.*}" +%FT%TZ 2>/dev/null || echo "$rp")")" 30
else
  echo "  MISSING AWS Backup recovery point in $vault"; rc=1
fi

# 3. logical pg_dump in S3
bucket="$(aws s3api list-buckets --query "Buckets[?starts_with(Name, 'conduit-$env-db-dumps-') && !contains(Name, '-dr-')].Name | [0]" --output text)"
if [ -n "$bucket" ] && [ "$bucket" != None ]; then
  obj="$(aws s3api list-objects-v2 --bucket "$bucket" --prefix "$env/daily/" --query 'sort_by(Contents,&LastModified)[-1].[Key,LastModified]' --output text 2>/dev/null || true)"
  key="$(awk '{print $1}' <<<"$obj")"
  mod="$(awk '{print $2}' <<<"$obj")"
  if [ -n "$mod" ] && [ "$mod" != None ]; then
    verdict "logical dump s3://$bucket/$key" "$(age_h "$mod")" 30
  else
    echo "  MISSING logical dump in s3://$bucket/$env/daily/"; rc=1
  fi
fi

# 4. restore verification (weekly)
ok="$(aws cloudwatch get-metric-statistics --namespace Conduit/Backup --metric-name RestoreVerified \
  --dimensions "Name=Environment,Value=$env" --start-time "$(date -u -d '8 days ago' +%FT%TZ)" --end-time "$(date -u +%FT%TZ)" \
  --period 604800 --statistics Sum --query 'Datapoints[].Sum | [0]' --output text)"
if [ -n "$ok" ] && [ "$ok" != None ] && [ "${ok%.*}" -ge 1 ]; then
  echo "  OK    restore verification passed in the last 8 days"
else
  echo "  STALE restore verification has not succeeded in the last 8 days"; rc=1
fi

exit "$rc"

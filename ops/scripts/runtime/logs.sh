#!/usr/bin/env bash
# Read or follow the logs of any tier from your terminal - no SSH, no host access.
# (Everything is also browsable in CloudWatch Logs / Logs Insights; saved queries and the
#  dashboard are linked from `tofu output dashboard_url`.)
#
#   ops/scripts/runtime/logs.sh <env> <source> [--since 1h] [--follow] [--errors] [--slow] [--filter '<pattern>']
#   ops/scripts/runtime/logs.sh <env> insights '<Logs Insights query>' [--since 1h]
#
# sources:  app        API (access + runtime + slow_query JSON lines, all tasks)
#           ecs        ECS task / service / deployment events (why a task stopped)
#           ops        migrations, backups, restore verification (tools tasks)
#           db         PostgreSQL server log (RDS)
#           cloudfront CDN access log
#           waf        WAF decisions (blocked / counted requests)
#           flow       VPC flow logs
#
# --errors = level error;  --slow = slow SQL queries;  --filter takes a CloudWatch filter pattern
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

env="${1:?usage: logs.sh <env> <source|insights> ... (see header)}"
src="${2:?usage: logs.sh <env> <source|insights> ... (see header)}"
shift 2
require_env "$env"

since="1h"
follow=0
pattern=""
query=""
if [ "$src" = insights ]; then
  query="${1:?usage: logs.sh <env> insights '<query>' [--since 1h]}"
  shift
fi
while [ $# -gt 0 ]; do
  case "$1" in
    --since) since="$2"; shift ;;
    --follow | -f) follow=1 ;;
    --errors) pattern='{ $.level = "error" }' ;;
    --slow) pattern='{ $.type = "slow_query" }' ;;
    --filter) pattern="$2"; shift ;;
    *) die "unknown option $1" 2 ;;
  esac
  shift
done

group_for() {
  case "$1" in
    app) echo "/conduit/$env/app" ;;
    ecs) echo "/aws/events/conduit/$env/ecs" ;;
    ops) echo "/conduit/$env/ops" ;;
    db) echo "/aws/rds/instance/$(db_identifier "$env")/postgresql" ;;
    cloudfront) echo "/conduit/$env/cloudfront" ;;
    waf) echo "aws-waf-logs-conduit-$env" ;;
    flow) echo "/conduit/$env/vpc-flow" ;;
    *) die "unknown source '$1' (app|ecs|ops|db|cloudfront|waf|flow|insights)" 2 ;;
  esac
}

if [ "$src" = insights ]; then
  # accept the same relative durations as `aws logs tail` (e.g. 30m, 6h, 2d)
  n="${since%[smhd]}"
  case "${since: -1}" in s) secs=$n ;; m) secs=$((n * 60)) ;; h) secs=$((n * 3600)) ;; d) secs=$((n * 86400)) ;; *) die "bad --since '$since'" 2 ;; esac
  now="$(date +%s)"
  qid="$(aws logs start-query --log-group-names "/conduit/$env/app" --start-time $((now - secs)) --end-time "$now" \
    --query-string "$query" --query queryId --output text)"
  while true; do
    res="$(aws logs get-query-results --query-id "$qid" --output json)"
    st="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["status"])' <<<"$res")"
    [ "$st" = Running ] || [ "$st" = Scheduled ] || break
    sleep 2
  done
  [ "$st" = Complete ] || die "query ended as $st"
  python3 -c '
import json, sys
d = json.load(sys.stdin)
for row in d["results"]:
    print("\t".join(f["value"] for f in row if f["field"] != "@ptr"))
' <<<"$res"
  exit 0
fi

group="$(group_for "$src")"
args=(logs tail "$group" --since "$since" --format short)
[ "$follow" = 1 ] && args+=(--follow)
[ -n "$pattern" ] && args+=(--filter-pattern "$pattern")
log "tailing $group (since $since)"
exec aws "${args[@]}"

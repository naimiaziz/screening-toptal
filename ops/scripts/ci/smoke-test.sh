#!/usr/bin/env bash
# Black-box smoke test of a deployed environment, through the public URL.
#
#   ops/scripts/ci/smoke-test.sh <site-url> [--expect-version <git-sha>] [--alb-host <alb-dns-name>]
#
# Verifies: SPA served + client-side routing works, API reachable and talking to the
# database, security headers present, the ALB refuses traffic that bypasses CloudFront,
# and (optionally) that EVERY sampled response comes from the expected release, i.e.
# the rolling deployment has really completed.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need curl jq grep awk

url="${1:?usage: smoke-test.sh <site-url> [--expect-version <sha>] [--alb-host <dns>]}"
url="${url%/}"
shift
expect=""
alb=""
while [ $# -gt 0 ]; do
  case "$1" in
    --expect-version) expect="$2"; shift 2 ;;
    --alb-host) alb="$2"; shift 2 ;;
    *) die "unknown argument $1" 2 ;;
  esac
done

fails=0

# expect <description> <command...> : run the command (retrying), record PASS/FAIL
expect_ok() {
  local desc="$1" tries=1 i
  shift
  [ "${RETRIES:-1}" -gt 1 ] && tries="$RETRIES"
  for ((i = 1; i <= tries; i++)); do
    if "$@" >/dev/null 2>&1; then
      log "PASS  $desc"
      return 0
    fi
    [ "$i" -lt "$tries" ] && sleep 5
  done
  log "FAIL  $desc"
  fails=$((fails + 1))
}

# helpers executed by expect_ok (each returns non-zero on failure)
spa_has_root() { grep -q '<app-root' <<<"$(curl -fsS --max-time 15 "$1")"; }
json_check() { curl -fsS --max-time 15 "$1" | jq -e "$2" >/dev/null; }
status_is() { [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$1")" = "$2" ]; }
has_header() { grep -qi "^$2:" <<<"$(curl -sI --max-time 15 "$1")"; }
alb_refuses() {
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://$1/api/tags" || true)"
  [ "$code" = 403 ] || [ "$code" = 000 ]
}

# 1. SPA + client side routing (CloudFront function rewrites to index.html)
RETRIES=6 expect_ok "SPA index served" spa_has_root "$url/"
RETRIES=3 expect_ok "SPA deep link falls back to index.html" spa_has_root "$url/article/some-client-side-route"

# 2. API alive and using the database (tags = SELECT on the DB)
RETRIES=6 expect_ok "GET /api/tags returns JSON from the database" json_check "$url/api/tags" '.tags | type == "array"'
RETRIES=3 expect_ok "GET /api/articles" json_check "$url/api/articles?limit=1" '.articlesCount >= 0'

# 3. API errors must reach the client untouched (not rewritten to index.html)
expect_ok "unknown article -> real 404 from the API" status_is "$url/api/articles/this-slug-does-not-exist" 404

# 4. Security headers
for h in strict-transport-security content-security-policy x-content-type-options x-frame-options; do
  expect_ok "header $h present" has_header "$url/" "$h"
done

# 5. Origin lock-down: the ALB must refuse requests that did not come through CloudFront
if [ -n "$alb" ]; then
  expect_ok "ALB rejects direct access" alb_refuses "$alb"
fi

# 6. Rollout completeness: sample many responses, all must be the expected release
if [ -n "$expect" ]; then
  seen=""
  for _ in $(seq 1 40); do
    v="$(curl -sI --max-time 15 "$url/api/tags" | tr -d '\r' | awk -F': ' 'tolower($1)=="x-app-version"{print $2}')"
    seen="$seen $v"
  done
  uniq_versions="$(tr ' ' '\n' <<<"$seen" | sed '/^$/d' | sort -u | tr '\n' ' ')"
  if [ "$uniq_versions" = "$expect " ]; then
    log "PASS  all sampled responses served by release ${expect:0:12}"
  else
    log "FAIL  expected only release ${expect:0:12}, saw: ${uniq_versions:-none}"
    fails=$((fails + 1))
  fi
fi

if [ "$fails" -gt 0 ]; then
  die "$fails smoke check(s) failed"
fi
log "smoke test passed"

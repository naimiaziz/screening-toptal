#!/usr/bin/env bash
# Run the load test against an environment and apply the regression gate.
#
#   ops/tests/perf/run-perf.sh <base-url> <env> <git-sha> [--update-baseline] [--no-s3]
#
#   --update-baseline   record this run as part of the rolling baseline (CI: only after the
#                       whole staging pipeline passed on the main branch)
#   --no-s3             keep the history in ./perf-history.json instead of S3 (local runs)
#
# Environment: DURATION, BROWSE_RPS, WRITE_RPS, SLO_SCALE are passed to k6 (see conduit.js).
# Exit code != 0 when an absolute SLO is violated or a relative regression is detected.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

base_url="${1:?usage: run-perf.sh <base-url> <env> <git-sha> [--update-baseline] [--no-s3]}"
env="${2:?usage: run-perf.sh <base-url> <env> <git-sha> [--update-baseline] [--no-s3]}"
sha="${3:?usage: run-perf.sh <base-url> <env> <git-sha> [--update-baseline] [--no-s3]}"
shift 3
update=()
use_s3=1
for a in "$@"; do
  case "$a" in
    --update-baseline) update=(--update) ;;
    --no-s3) use_s3=0 ;;
    *) echo "unknown option $a" >&2; exit 2 ;;
  esac
done

out="${PERF_OUT_DIR:-$PWD}"
mkdir -p "$out"
summary="$out/k6-summary.json"
rm -f "$summary"

k6_rc=0
k6 run --quiet -e "BASE_URL=$base_url" -e "SUMMARY_FILE=$summary" "$HERE/k6/conduit.js" || k6_rc=$?
[ -f "$summary" ] || { echo "k6 produced no summary (exit $k6_rc) - the test could not run" >&2; exit 2; }

gate=(python3 "$HERE/compare_perf.py" --summary "$summary" --env "$env" --sha "$sha" "${update[@]}")
if [ "$use_s3" = 1 ]; then
  account="$(aws sts get-caller-identity --query Account --output text)"
  gate+=(--bucket "conduit-artifacts-$account" --publish-metrics)
else
  gate+=(--history-file "$out/perf-history.json")
fi
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && gate+=(--report "$GITHUB_STEP_SUMMARY")

gate_rc=0
"${gate[@]}" || gate_rc=$?

# k6 already failed on absolute SLOs (exit 99); the gate may add relative regressions
[ "$k6_rc" -eq 0 ] && [ "$gate_rc" -eq 0 ]

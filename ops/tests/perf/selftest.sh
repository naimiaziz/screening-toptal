#!/usr/bin/env bash
# Self-test of the performance gate: proves that a slowdown IS detected and a healthy run passes.
# Needs: node, k6, python3. No AWS, no database (uses ops/tests/perf/mock/mock-api.js).
#
#   ops/tests/perf/selftest.sh
#
# 1. three healthy runs build the baseline (warm-up)      -> gate passes, baseline recorded
# 2. a fourth healthy run                                  -> gate passes against the baseline
# 3. a run where /api/articles is +80 ms slower            -> gate MUST fail and name the endpoint
# 4. the regressed run must NOT have been added to the baseline
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'kill "${mock_pid:-0}" 2>/dev/null || true; rm -rf "$work"' EXIT
port="${PORT:-3999}"
export DURATION="${DURATION:-12s}" BROWSE_RPS="${BROWSE_RPS:-60}" WRITE_RPS="${WRITE_RPS:-6}" SEED_ARTICLES=15

start_mock() { # slow-ms
  [ -n "${mock_pid:-}" ] && kill "$mock_pid" 2>/dev/null && wait "$mock_pid" 2>/dev/null || true
  PORT="$port" SLOW_MS="$1" node "$HERE/mock/mock-api.js" >"$work/mock.log" 2>&1 &
  mock_pid=$!
  for _ in $(seq 1 40); do
    curl -fs "http://127.0.0.1:$port/health" >/dev/null 2>&1 && return 0
    sleep 0.25
  done
  echo "mock api did not start" >&2
  exit 1
}

run() { # label sha extra-args...
  local label="$1" sha="$2"
  shift 2
  echo "---- $label"
  PERF_OUT_DIR="$work" "$HERE/run-perf.sh" "http://127.0.0.1:$port" selftest "$sha" --no-s3 "$@"
}

start_mock 0
for i in 1 2 3; do run "healthy baseline run $i" "base$i" --update-baseline; done
run "healthy run 4 (must pass)" healthy4 --update-baseline
echo "baseline has $(python3 -c "import json;print(len(json.load(open('$work/perf-history.json'))['runs']))") runs"

start_mock 80
if run "slowed run (+80 ms on /api/articles) - must FAIL" slow5 --update-baseline; then
  echo "SELFTEST FAILED: the regression was not detected" >&2
  exit 1
fi
runs_after="$(python3 -c "import json;print(len(json.load(open('$work/perf-history.json'))['runs']))")"
[ "$runs_after" = 4 ] || { echo "SELFTEST FAILED: regressed run polluted the baseline ($runs_after runs)" >&2; exit 1; }
echo "SELFTEST OK: healthy runs pass, the regression is caught, the baseline stays clean"

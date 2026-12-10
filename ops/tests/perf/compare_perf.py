#!/usr/bin/env python3
"""Performance-regression gate.

Compares the k6 summary of the current run (written by conduit.js -> k6-summary.json) with
the rolling median of the previous runs of the same environment, and fails the pipeline
when an endpoint got meaningfully slower.

    compare_perf.py --summary k6-summary.json --env staging --sha <git-sha> \
        --bucket conduit-artifacts-123456789012 [--update] [--publish-metrics]

Why a rolling median instead of a fixed number or "the previous run":
  * a fixed threshold only trips when things are already bad (the absolute SLOs in the k6
    script do that); creeping regressions of 10-30 % go unnoticed for months
  * the previous run alone is noisy (one slow neighbour on a shared host = false alarm)
  * the median of the last N runs is robust against outliers and follows legitimate
    improvements automatically

An endpoint regresses when BOTH hold (so tiny absolute changes on fast endpoints and
percentage noise on slow ones do not flap the pipeline):
    current_p95 > baseline_p95 * (1 + tolerance)        (default +20 %)
    current_p95 - baseline_p95 > min_abs_ms             (default 25 ms)

History lives in S3 (perf/<env>/history.json). A run is only added to the baseline with
--update and only when it did not regress, so a regression can never become the new normal.
With fewer than --warmup recorded runs the gate reports but does not fail (no baseline yet).
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

MAX_HISTORY = 60
MIN_SAMPLES = 30  # endpoints with fewer requests are too noisy to judge


# ---------------------------------------------------------------------------- history I/O
def _aws(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["aws", *args], capture_output=True, text=True, check=check)


def load_history(args: argparse.Namespace) -> dict:
    empty = {"version": 1, "runs": []}
    if args.history_file:
        p = Path(args.history_file)
        return json.loads(p.read_text()) if p.exists() else empty
    if not args.bucket:
        return empty
    uri = f"s3://{args.bucket}/{args.history_key}"
    with tempfile.TemporaryDirectory() as tmp:
        dst = Path(tmp) / "history.json"
        res = _aws("s3", "cp", "--only-show-errors", uri, str(dst), check=False)
        if res.returncode != 0:
            if "404" in res.stderr or "does not exist" in res.stderr or "Not Found" in res.stderr:
                return empty
            sys.exit(f"cannot read {uri}: {res.stderr.strip()}")
        return json.loads(dst.read_text())


def save_history(args: argparse.Namespace, history: dict) -> None:
    history["runs"] = history["runs"][-MAX_HISTORY:]
    if args.history_file:
        Path(args.history_file).write_text(json.dumps(history, indent=2))
        return
    uri = f"s3://{args.bucket}/{args.history_key}"
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "history.json"
        src.write_text(json.dumps(history, indent=2))
        _aws("s3", "cp", "--only-show-errors", str(src), uri)


# ---------------------------------------------------------------------------- comparison
def compare(current: dict, runs: list[dict], tolerance: float, min_abs_ms: float, window: int) -> dict:
    recent = runs[-window:]
    rows = []
    regressions = []

    def judge(name: str, cur: dict, past: list[dict]) -> None:
        if cur.get("count", 0) < MIN_SAMPLES:
            rows.append({"name": name, "status": "skipped", "note": f"only {cur.get('count', 0)} samples"})
            return
        hist_p95 = [r["p95"] for r in past if r and r.get("count", 0) >= MIN_SAMPLES]
        hist_p99 = [r["p99"] for r in past if r and r.get("count", 0) >= MIN_SAMPLES]
        row = {"name": name, "p95": cur["p95"], "p99": cur["p99"], "count": cur["count"]}
        if not hist_p95:
            row.update(status="new", base_p95=None, delta_pct=None)
        else:
            base = statistics.median(hist_p95)
            delta = cur["p95"] - base
            pct = (delta / base * 100) if base else 0.0
            row.update(base_p95=base, base_p99=statistics.median(hist_p99), delta_ms=delta, delta_pct=pct)
            if cur["p95"] > base * (1 + tolerance) and delta > min_abs_ms:
                row["status"] = "REGRESSION"
                regressions.append(name)
            elif cur["p95"] < base * (1 - tolerance) and -delta > min_abs_ms:
                row["status"] = "faster"
            else:
                row["status"] = "ok"
        rows.append(row)

    judge("OVERALL", current["overall"], [r.get("overall") for r in recent])
    for ep in sorted(current["endpoints"]):
        judge(ep, current["endpoints"][ep], [r.get("endpoints", {}).get(ep) for r in recent])

    # error rate: absolute floor of +0.5 percentage points over the median of the past runs
    past_err = [r.get("error_rate", 0.0) for r in recent]
    base_err = statistics.median(past_err) if past_err else 0.0
    err_regressed = current["error_rate"] > base_err + 0.005
    if err_regressed:
        regressions.append("error_rate")
    return {"rows": rows, "regressions": regressions, "base_error_rate": base_err, "error_regressed": err_regressed}


def render(current: dict, result: dict, n_history: int, warmup: bool, args: argparse.Namespace) -> str:
    out = [f"### Performance gate - {args.env} - {args.sha[:12]}", ""]
    if warmup:
        out += [
            f"> Warm-up: only {n_history} previous run(s) recorded (need {args.warmup}). "
            "Relative regressions are reported but do **not** fail the pipeline yet; absolute SLOs still do.",
            "",
        ]
    out += [
        f"Baseline = median p95 of the last {min(n_history, args.window)} run(s); "
        f"regression = p95 > +{args.tolerance * 100:.0f}% **and** > +{args.min_abs_ms:.0f} ms.",
        "",
        "| endpoint | requests | p95 ms | baseline p95 | change | p99 ms | verdict |",
        "|---|---:|---:|---:|---:|---:|---|",
    ]
    for r in result["rows"]:
        if r["status"] == "skipped":
            out.append(f"| {r['name']} | - | - | - | - | - | skipped ({r['note']}) |")
            continue
        base = f"{r['base_p95']:.1f}" if r.get("base_p95") is not None else "-"
        chg = f"{r['delta_pct']:+.1f}%" if r.get("delta_pct") is not None else "-"
        flag = {"REGRESSION": "**REGRESSION**", "faster": "faster", "ok": "ok", "new": "new"}[r["status"]]
        out.append(f"| {r['name']} | {r['count']} | {r['p95']:.1f} | {base} | {chg} | {r['p99']:.1f} | {flag} |")
    out += [
        "",
        f"error rate: {current['error_rate'] * 100:.2f}% (baseline {result['base_error_rate'] * 100:.2f}%)"
        f"{' **REGRESSION**' if result['error_regressed'] else ''}, "
        f"checks passed: {current['checks_pass_rate'] * 100:.2f}%, "
        f"dropped iterations: {int(current['dropped_iterations'])}",
    ]
    if current.get("thresholds_failed"):
        out += ["", "Absolute SLO breaches:"] + [f"- {t}" for t in current["thresholds_failed"]]
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------- metrics
def publish_metrics(current: dict, args: argparse.Namespace) -> None:
    dims = f"Environment={args.env}"
    for name, value, unit in (
        ("LoadTestP95Ms", current["overall"]["p95"], "Milliseconds"),
        ("LoadTestErrorRatePct", current["error_rate"] * 100, "Percent"),
    ):
        res = _aws("cloudwatch", "put-metric-data", "--namespace", "Conduit/Perf", "--metric-name", name,
                   "--value", f"{value:.3f}", "--unit", unit, "--dimensions", dims, check=False)
        if res.returncode != 0:
            print(f"warning: could not publish {name}: {res.stderr.strip()}", file=sys.stderr)


# ---------------------------------------------------------------------------- main
def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--summary", required=True, help="k6-summary.json written by conduit.js")
    ap.add_argument("--env", required=True)
    ap.add_argument("--sha", required=True)
    ap.add_argument("--bucket", help="artifacts bucket holding the history (S3)")
    ap.add_argument("--history-key", help="default: perf/<env>/history.json")
    ap.add_argument("--history-file", help="use a local history file instead of S3 (tests, local runs)")
    ap.add_argument("--tolerance", type=float, default=0.20, help="allowed relative p95 increase (0.20 = 20%%)")
    ap.add_argument("--min-abs-ms", type=float, default=25.0, help="ignore increases smaller than this")
    ap.add_argument("--window", type=int, default=10, help="number of previous runs forming the baseline")
    ap.add_argument("--warmup", type=int, default=3, help="runs needed before relative regressions fail the gate")
    ap.add_argument("--report", help="write the markdown report here (e.g. $GITHUB_STEP_SUMMARY)")
    ap.add_argument("--update", action="store_true", help="append this run to the history if it did not regress")
    ap.add_argument("--publish-metrics", action="store_true", help="publish Conduit/Perf metrics to CloudWatch")
    args = ap.parse_args()
    args.history_key = args.history_key or f"perf/{args.env}/history.json"
    if not args.bucket and not args.history_file:
        ap.error("need --bucket or --history-file")

    current = json.loads(Path(args.summary).read_text())
    history = load_history(args)
    runs = history["runs"]
    warmup = len(runs) < args.warmup

    result = compare(current, runs, args.tolerance, args.min_abs_ms, args.window)
    report = render(current, result, len(runs), warmup, args)
    print(report)
    if args.report:
        with open(args.report, "a", encoding="utf-8") as fh:
            fh.write(report)

    if args.publish_metrics:
        publish_metrics(current, args)

    failed = bool(result["regressions"]) and not warmup
    slo_failed = bool(current.get("thresholds_failed"))

    if args.update and not failed and not slo_failed:
        runs.append({
            "sha": args.sha,
            "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
            "overall": current["overall"],
            "endpoints": current["endpoints"],
            "error_rate": current["error_rate"],
        })
        save_history(args, history)
        print(f"baseline updated ({len(runs)} run(s) recorded)")
    elif args.update:
        print("baseline NOT updated: this run regressed or breached an SLO")

    if failed:
        print(f"PERFORMANCE REGRESSION in: {', '.join(result['regressions'])}", file=sys.stderr)
        return 1
    if slo_failed:
        print("absolute SLO breach (see list above)", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

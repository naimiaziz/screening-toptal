#!/usr/bin/env python3
"""Generates architecture/architecture.svg and architecture/pipeline.svg (+ PNG via rsvg-convert).

Kept as code so the diagrams stay in sync with the platform:  python3 architecture/build_diagrams.py
"""
from __future__ import annotations

import html
import shutil
import subprocess
from pathlib import Path

OUT = Path(__file__).resolve().parent
FONT = "Inter, 'DejaVu Sans', Arial, sans-serif"

# palette: one hue per concern, light fill + strong stroke
C = {
    "edge": ("#EDE7F6", "#5E35B1"),
    "app": ("#FFF3E0", "#E65100"),
    "data": ("#E3F2FD", "#1565C0"),
    "obs": ("#E8F5E9", "#2E7D32"),
    "sec": ("#FFEBEE", "#C62828"),
    "ci": ("#F3F4F6", "#37474F"),
    "net": ("#FAFAFA", "#90A4AE"),
    "dr": ("#FFFDE7", "#F9A825"),
}
INK = "#1F2933"
MUTED = "#52606D"


class Svg:
    def __init__(self, w: int, h: int, title: str):
        self.w, self.h = w, h
        self.items: list[str] = []
        self.defs = """
<defs>
  <marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
    <path d="M0,0 L10,5 L0,10 z" fill="#52606D"/></marker>
  <marker id="arrB" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
    <path d="M0,0 L10,5 L0,10 z" fill="#1565C0"/></marker>
  <marker id="arrG" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
    <path d="M0,0 L10,5 L0,10 z" fill="#2E7D32"/></marker>
  <marker id="arrP" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
    <path d="M0,0 L10,5 L0,10 z" fill="#5E35B1"/></marker>
  <marker id="arrO" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
    <path d="M0,0 L10,5 L0,10 z" fill="#E65100"/></marker>
</defs>"""
        self.title = title

    def add(self, s: str) -> None:
        self.items.append(s)

    def text(self, x, y, s, size=13, weight=400, fill=INK, anchor="start", italic=False):
        style = ' font-style="italic"' if italic else ""
        self.add(
            f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" '
            f'fill="{fill}" text-anchor="{anchor}"{style}>{html.escape(s)}</text>'
        )

    def box(self, x, y, w, h, title, sub=(), kind="app", r=10, dash=False, title_size=14, sub_size=11.5, align="center"):
        fill, stroke = C[kind]
        d = ' stroke-dasharray="6 4"' if dash else ""
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" stroke="{stroke}" stroke-width="1.6"{d}/>')
        cx = x + w / 2 if align == "center" else x + 12
        anchor = "middle" if align == "center" else "start"
        ty = y + 8 + title_size
        self.text(cx, ty, title, title_size, 700, INK, anchor)
        for i, line in enumerate(sub):
            self.text(cx, ty + 4 + (i + 1) * (sub_size + 3.5), line, sub_size, 400, MUTED, anchor)

    def group(self, x, y, w, h, label, kind="net", dash=True, label_size=13, label_right=False):
        fill, stroke = C[kind]
        d = ' stroke-dasharray="7 5"' if dash else ""
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="14" fill="{fill}" fill-opacity="0.55" stroke="{stroke}" stroke-width="1.5"{d}/>')
        if label_right:
            self.text(x + w - 14, y + 20, label, label_size, 700, stroke, "end")
        else:
            self.text(x + 14, y + 20, label, label_size, 700, stroke)

    def arrow(self, pts, label=None, color="#52606D", marker="arr", lx=None, ly=None, both=False, dash=False, width=1.8, rot=False):
        d = "M" + " L".join(f"{x},{y}" for x, y in pts)
        ds = ' stroke-dasharray="5 4"' if dash else ""
        start = f' marker-start="url(#{marker})"' if both else ""
        self.add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}"{ds} marker-end="url(#{marker})"{start}/>')
        if label:
            if lx is None:
                lx = (pts[0][0] + pts[-1][0]) / 2
            if ly is None:
                ly = (pts[0][1] + pts[-1][1]) / 2 - 6
            tr = f' transform="rotate(-90 {lx} {ly})"' if rot else ""
            self.add(
                f'<text x="{lx}" y="{ly}"{tr} font-family="{FONT}" font-size="11" fill="{color}" text-anchor="middle" '
                f'paint-order="stroke" stroke="#ffffff" stroke-width="4" stroke-linejoin="round">{html.escape(label)}</text>'
            )

    def pill(self, x, y, w, text, kind="app", h=22, size=11):
        fill, stroke = C[kind]
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{h/2}" fill="{fill}" stroke="{stroke}" stroke-width="1.2"/>')
        self.text(x + w / 2, y + h / 2 + 4, text, size, 600, INK, "middle")

    def save(self, name: str) -> Path:
        body = "\n".join(self.items)
        svg = (
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}" width="{self.w}" height="{self.h}" '
            f'role="img" aria-label="{html.escape(self.title)}">{self.defs}'
            f'<rect width="{self.w}" height="{self.h}" fill="#FFFFFF"/>{body}</svg>'
        )
        p = OUT / f"{name}.svg"
        p.write_text(svg, encoding="utf-8")
        if shutil.which("rsvg-convert"):
            subprocess.run(["rsvg-convert", "-w", str(self.w * 2), "-o", str(OUT / f"{name}.png"), str(p)], check=True)
        return p


# ======================================================================================
# 1. Runtime architecture
# ======================================================================================
def architecture() -> None:
    s = Svg(1700, 1010, "Conduit on AWS - runtime architecture")
    s.text(40, 44, "Conduit on AWS: scalable, secure, continuously delivered", 26, 800)
    s.text(40, 68, "Production shape: three tiers in one VPC across 3 AZs. Staging (live): 2 AZs, one NAT, single-AZ db.t4g.micro, Fargate Spot. Everything is code: OpenTofu + one Dockerfile.", 13.5, 400, MUTED)

    # --- users / dns
    s.box(40, 170, 150, 64, "Browser", ["HTTPS only"], "net")
    s.box(40, 290, 150, 64, "Route 53", ["alias -> CloudFront"], "edge")
    s.arrow([(115, 234), (115, 290)], "DNS", lx=135, ly=266)

    # --- edge tier
    s.group(240, 120, 300, 440, "TIER 1 - EDGE (global)", "edge")
    s.box(262, 150, 256, 158, "CloudFront + AWS WAF", ["TLS 1.2+, HTTP/3, ACM certificate", "security headers (HSTS, CSP)", "WAF: AWS managed rule groups", "rate limit 6000 req / 5 min / IP", "login + register: 100 / 5 min / IP", "WAF + CDN logs -> CloudWatch"], "edge")
    s.box(262, 328, 256, 96, "S3: SPA bucket", ["private, Origin Access Control", "fingerprinted assets (immutable)", "index.html: no-cache, deployed last"], "data")
    s.box(262, 444, 256, 96, "Origin lock-down", ["ALB SG = CloudFront prefix list only", "secret X-Origin-Verify header", "anything else gets 403"], "sec")
    s.arrow([(190, 202), (262, 202)], "HTTPS", lx=226, ly=192)
    s.arrow([(390, 308), (390, 328)], "/*", lx=410, ly=322)

    # --- VPC
    s.group(590, 110, 700, 840, "VPC 10.10.0.0/16  -  3 Availability Zones (a / b / c)", "net", dash=False)

    # public tier
    s.group(610, 140, 660, 150, "Public subnets", "edge")
    s.box(632, 176, 250, 96, "Application Load Balancer", ["HTTPS (ACM) + HTTP->HTTPS", "health: /health (DB-independent)", "access logs -> S3", "drop invalid headers"], "edge")
    s.box(906, 176, 168, 96, "NAT gateway x3", ["one per AZ (prod)", "outbound only:", "AWS APIs, Docker Hub"], "net")
    s.box(1094, 176, 158, 96, "VPC endpoints", ["S3 gateway + ECR,", "ECS, Logs, Secrets,", "Monitoring (interface)"], "net")
    s.arrow([(518, 230), (632, 230)], "/api/*", lx=575, ly=220, color="#5E35B1", marker="arrP")

    # app tier
    s.group(610, 310, 660, 330, "TIER 2 - APPLICATION  (private subnets, no public IPs, no SSH)", "app", label_right=True)
    s.box(630, 340, 620, 160, "", [], "app", r=12)
    s.text(645, 362, "ECS Fargate service (ARM64): image by digest, 3 to 12 tasks, scales on CPU + requests/target", 12, 700, "#E65100")
    for i, az in enumerate(["a", "b", "c"]):
        x = 648 + i * 198
        s.box(x, 378, 182, 112, f"API task - AZ {az}", ["Node 22 + Express API", "non-root, read-only rootfs", "JSON logs -> CloudWatch", "secrets injected by ECS"], "app", title_size=13, sub_size=11)
    s.box(630, 520, 250, 100, "tools tasks (Fargate)", ["one-off migrate; daily pg_dump", "+ restore proof 2x/week via", "EventBridge Scheduler"], "app", title_size=13, sub_size=11)
    s.box(1000, 520, 250, 100, "Rolling deployment", ["ECS rolling, 100% healthy floor,", "circuit breaker + auto-rollback", "on 5xx / p99 alarms"], "obs", title_size=13, sub_size=11)
    s.arrow([(757, 272), (757, 340)], "HTTP :3000", lx=805, ly=304, color="#E65100", marker="arrO")

    # data tier
    s.group(610, 660, 660, 270, "TIER 3 - DATA  (isolated subnets: no internet route at all)", "data", label_right=True)
    s.box(640, 700, 250, 112, "RDS PostgreSQL 16 - primary", ["AZ a, gp3 100 GB (autoscale to 1 TB)", "KMS encrypted, TLS enforced", "least-privilege role conduit_app", "Performance Insights, slow-query log"], "data", title_size=13, sub_size=11)
    s.box(990, 700, 250, 112, "RDS standby (Multi-AZ)", ["AZ b, synchronous replication", "automatic failover ~60-120 s", "35-day point-in-time recovery", "daily snapshots, deletion protection"], "data", title_size=13, sub_size=11)
    s.arrow([(890, 756), (990, 756)], "sync", both=True, color="#1565C0", marker="arrB", lx=940, ly=746)
    s.arrow([(940, 500), (940, 650), (765, 650), (765, 700)], "SQL over TLS :5432", lx=850, ly=646, color="#1565C0", marker="arrB")
    s.box(640, 836, 600, 70, "Security-group chain: CloudFront prefix list -> ALB -> app -> RDS", ["each rule references the previous tier's security group, never a CIDR range"], "sec", title_size=12.5, sub_size=11)

    # --- right column: regional services
    s.group(1330, 110, 340, 450, "Regional services", "net")
    s.box(1350, 144, 300, 86, "CloudWatch", ["logs for every tier, metrics, dashboard,", "Logs Insights queries, alarms,", "anomaly detection on p95 latency"], "obs", title_size=13, sub_size=11)
    s.box(1350, 244, 300, 70, "SNS -> email / pager", ["deploy guard + SLO + backup alarms"], "obs", title_size=13, sub_size=11)
    s.box(1350, 328, 300, 70, "Secrets Manager + KMS", ["RDS master (managed), app DB, JWT", "one CMK per environment"], "sec", title_size=13, sub_size=11)
    s.box(1350, 412, 300, 64, "ECR + SSM", ["immutable images, scan on push;", "ECS Exec, release parameters"], "sec", title_size=13, sub_size=11)
    s.box(1350, 488, 300, 56, "S3: artifacts (versioned)", ["frontend builds, SBOMs, perf baselines"], "data", title_size=12.5, sub_size=11)
    s.arrow([(1250, 440), (1310, 440), (1310, 186), (1350, 186)], "logs + metrics", lx=1302, ly=330, color="#2E7D32", marker="arrG", dash=True, rot=True)
    s.arrow([(1500, 230), (1500, 244)], None, color="#2E7D32", marker="arrG")

    # backups + DR
    s.group(1330, 590, 340, 360, "Backups and disaster recovery", "dr", dash=False)
    s.box(1350, 626, 300, 72, "RDS automated backups + PITR", ["35 days, restore to any second"], "data", title_size=13, sub_size=11)
    s.box(1350, 710, 300, 72, "AWS Backup vault", ["daily 35 d + monthly 365 d, vault lock"], "data", title_size=13, sub_size=11)
    s.box(1350, 794, 300, 72, "S3 logical dumps (pg_dump)", ["daily Fargate task, SSE-KMS,", "versioned; restore proof 2x/week"], "data", title_size=13, sub_size=11)
    s.box(1350, 878, 300, 56, "DR region (optional): vault copy + S3 replica", [], "dr", title_size=12.5)
    s.arrow([(1240, 742), (1350, 662)], None, color="#1565C0", marker="arrB")
    s.arrow([(1240, 770), (1350, 746)], None, color="#1565C0", marker="arrB")

    # --- delivery plane
    s.group(40, 575, 500, 390, "DELIVERY PLANE  (see pipeline diagram)", "ci", dash=False)
    s.box(60, 611, 220, 72, "GitHub + Toptal git", ["PRs, reviews, branch protection"], "ci", title_size=13, sub_size=11)
    s.box(300, 611, 220, 72, "GitHub Actions", ["OIDC -> short-lived AWS roles", "no stored credentials"], "ci", title_size=13, sub_size=11)
    s.box(60, 707, 220, 96, "Docker -> ECR", ["build api + tools images", "ONCE per commit, deploy", "by immutable digest"], "ci", title_size=13, sub_size=11)
    s.box(300, 707, 220, 96, "Terraform / OpenTofu", ["all infrastructure as code", "S3 state, native locking", "plan on every PR"], "ci", title_size=13, sub_size=11)
    s.box(60, 827, 460, 120, "Quality gates before production", ["lint + unit tests + bundle budget", "API contract tests (Hurl), Playwright e2e on staging", "k6 load test vs rolling baseline, expand-only migrations", "IaC / shell / workflow linters, SBOM"], "obs", title_size=13, sub_size=11)
    s.arrow([(280, 647), (300, 647)], None)
    s.arrow([(410, 683), (410, 707)], None)
    s.arrow([(170, 683), (170, 707)], None)
    s.arrow([(520, 755), (570, 755), (570, 420), (630, 420)], "image + apply", lx=562, ly=600, color="#E65100", marker="arrO", rot=True)

    s.save("architecture")


# ======================================================================================
# 2. Delivery pipeline
# ======================================================================================
def pipeline() -> None:
    s = Svg(1960, 700, "Conduit delivery pipeline")
    s.text(40, 44, "Delivery pipeline: build once, promote the same artifact", 26, 800)
    s.text(40, 68, "A branch push is tested and deployed to staging; main reuses that build; a tag makes it a version; production is a manual Deploy of a tag. Every job assumes its own OIDC role.", 13.5, 400, MUTED)

    cols = [
        ("BRANCH PUSH / PR", 40, "ci", [
            ("Lint, unit tests, audit", "Jest (API), Vitest (SPA)"),
            ("Build + bundle budget", "nx build, ng build prod"),
            ("API contract tests", "release images + Postgres + Hurl,", "API as the least-privilege role"),
            ("Migration guard", "expand-only SQL check (PR)"),
            ("IaC checks", "tofu fmt/validate, tflint,", "hadolint, shellcheck, actionlint"),
            ("Terraform plan", "changed layers only, read-only role"),
        ]),
        ("PUBLISH  (same run)", 330, "app", [
            ("Build images once", "api + tools, ARM64, GHA layer cache,", "ECR tags sha + tree hash (immutable)"),
            ("Package SPA", "frontend to S3 releases/<sha>/"),
            ("SBOM", "CycloneDX per release"),
            ("Skip if built", "same sha already in ECR: reused"),
        ]),
        ("STAGING  (same run)", 620, "data", [
            ("deploy.sh staging <sha>", "images resolved to digests"),
            ("Migrate only if needed", "schema fingerprint changed ->", "one-off Fargate task (tools image)"),
            ("Rolling deploy on Spot", "service stack -> ECS, guard alarms"),
            ("Frontend + smoke test", "every sampled response is the new sha"),
            ("Hurl core flow", "blocking; full spec suite report-only"),
            ("Playwright e2e", "report-only; k6 gate switched off"),
        ]),
        ("MAIN + TAG", 910, "ci", [
            ("Merge to main", "build found by git tree hash,", "re-tagged: nothing rebuilt or deployed"),
            ("Tag vX.Y.Z", "ECR tag vX.Y.Z on the same digest,", "GitHub Release with notes"),
            ("Versions are kept", "ECR lifecycle never expires v*"),
        ]),
        ("PRODUCTION  (manual Deploy)", 1200, "sec", [
            ("Pick a tag + environment", "branches are refused"),
            ("Environment reviewers", "GitHub production environment"),
            ("RDS snapshot", "restore point before any change"),
            ("Migrate if needed", "backward compatible changes only"),
            ("Rolling deploy", "ECS 100% min / 200% max healthy"),
            ("Smoke + frontend", "S3 sync, CloudFront invalidation"),
        ]),
    ]
    for title, x, kind, rows in cols:
        fill, stroke = C[kind]
        w = 260
        s.add(f'<rect x="{x}" y="100" width="{w}" height="470" rx="12" fill="{fill}" fill-opacity="0.6" stroke="{stroke}" stroke-width="1.6"/>')
        s.text(x + w / 2, 128, title, 14, 800, stroke, "middle")
        y = 150
        for head, *subs in rows:
            s.text(x + 16, y + 14, head, 13, 700)
            for i, sub in enumerate(subs):
                s.text(x + 16, y + 30 + i * 15, sub, 11.5, 400, MUTED)
            y += 50 + 15 * (len(subs) - 1)
    for x1, x2 in [(300, 330), (590, 620), (880, 910), (1170, 1200)]:
        s.arrow([(x1, 335), (x2, 335)], None, width=2.6)

    # right: feedback + operations
    s.group(1490, 100, 430, 470, "AFTER THE DEPLOY", "obs", dash=False)
    items = [
        ("Auto-rollback", "deploy.sh re-applies the previous digests", "and frontend (SSM current / previous)"),
        ("Rollback in one tick", "Deploy workflow, \"rollback\" ticked:", "API + SPA, no migration (expand-only)"),
        ("Observability", "deploy markers on the dashboard", "next to latency and error graphs"),
        ("Synthetic probe", "GitHub cron hits the production URL", "every 15 min, independent of AWS"),
        ("Backups proven", "restore proof twice a week;", "alarm if the proof ever stops"),
    ]
    y = 140
    for head, a, b in items:
        s.text(1510, y + 14, head, 13, 700)
        s.text(1510, y + 32, a, 11.5, 400, MUTED)
        s.text(1510, y + 47, b, 11.5, 400, MUTED)
        y += 84
    s.arrow([(1460, 335), (1490, 335)], None, width=2.6)

    # bottom: failure paths
    s.box(40, 600, 1880, 70, "If anything fails the pipeline stops, and the environment keeps serving the previous release.", ["Immutable images + ECS health checks + circuit breaker + 5xx / p99 guard alarms + 100% healthy floor: never a half-deployed state visible to users; the digest that passed staging is the one promoted."], "net", title_size=14, sub_size=12.5)
    s.save("pipeline")


if __name__ == "__main__":
    architecture()
    pipeline()
    print("written:", ", ".join(sorted(p.name for p in OUT.glob("*.svg")) + sorted(p.name for p in OUT.glob("*.png"))))

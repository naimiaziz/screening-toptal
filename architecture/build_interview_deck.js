const pptxgen = require("pptxgenjs");
const { applyTheme } = require("/Users/aziz/.claude/skills/synced/dad07eff-f274-4ff8-955a-f8da6c55250d_3ca368f3-cd3c-4042-a9e9-dbe63ec782c3/pptx/scripts/apply_theme.js");

const OUT = process.argv[2] || "deck.pptx";
const THEME = {
  name: "Conduit Delivery",
  headFontFace: "Cambria",
  bodyFontFace: "Calibri",
  colors: {
    dk1: "15202B", lt1: "FFFFFF", dk2: "1F3A4A", lt2: "E6EEF2",
    accent1: "D7261E", accent2: "2E6F8E", accent3: "5B6B75", accent4: "9FB8C6",
    accent5: "F2B8B4", accent6: "3F8F6B", hlink: "2E6F8E", folHlink: "5B6B75",
  },
};
const HEX = { ink: "15202B", dark: "1F3A4A", pale: "E6EEF2", red: "D7261E", slate: "2E6F8E", mute: "5B6B75", line: "9FB8C6", white: "FFFFFF" };

const pres = new pptxgen();
pres.layout = "LAYOUT_WIDE"; // 13.33 x 7.5
pres.theme = { headFontFace: THEME.headFontFace, bodyFontFace: THEME.bodyFontFace };
pres.title = "Conduit on AWS - continuous delivery";
const C = pres.SchemeColor;

// ---------- layouts
pres.defineSlideMaster({
  title: "DARK_TITLE",
  background: { color: HEX.dark },
  objects: [
    { placeholder: { options: { name: "title", type: "title", x: 0.8, y: 2.2, w: 11.7, h: 1.9, fontSize: 44, bold: true, color: C.background1, valign: "bottom" }, text: "" } },
    { placeholder: { options: { name: "body", type: "body", x: 0.8, y: 4.35, w: 11.7, h: 1.4, fontSize: 20, color: C.accent4, valign: "top" }, text: "" } },
  ],
});
pres.defineSlideMaster({
  title: "SECTION",
  background: { color: HEX.dark },
  objects: [
    { placeholder: { options: { name: "title", type: "title", x: 0.8, y: 2.6, w: 11.7, h: 1.3, fontSize: 40, bold: true, color: C.background1, valign: "middle" }, text: "" } },
    { placeholder: { options: { name: "body", type: "body", x: 0.8, y: 3.95, w: 11.7, h: 1.0, fontSize: 18, color: C.accent4, valign: "top" }, text: "" } },
  ],
  slideNumber: { x: 12.3, y: 6.95, w: 0.6, h: 0.35, fontSize: 10, color: C.accent4 },
});
pres.defineSlideMaster({
  title: "CONTENT",
  background: { color: HEX.white },
  objects: [
    { placeholder: { options: { name: "title", type: "title", x: 0.6, y: 0.35, w: 12.1, h: 0.85, fontSize: 32, bold: true, color: C.text1, valign: "middle" }, text: "" } },
  ],
  slideNumber: { x: 12.3, y: 6.95, w: 0.6, h: 0.35, fontSize: 10, color: C.accent3 },
});

// ---------- helpers (fresh option objects every call)
let nObj = 0;
const id = (p) => `${p}-${++nObj}`;
function box(s, x, y, w, h, title, sub, o = {}) {
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, {
    x, y, w, h, rectRadius: 0.06, objectName: id("box"),
    fill: { color: o.fill || HEX.white }, line: { color: o.stroke || HEX.ink, width: o.bw || 1.25, dashType: o.dash || "solid" },
  });
  const runs = [{ text: title, options: { bold: true, fontSize: o.ts || 13, color: o.tc || HEX.ink, breakLine: !!sub } }];
  if (sub) runs.push({ text: sub, options: { fontSize: o.ss || 11, color: o.sc || HEX.mute } });
  s.addText(runs, { x: x + 0.06, y, w: w - 0.12, h, align: "center", valign: "middle", margin: 0, isTextBox: true, objectName: id("lbl") });
}
function line(s, x1, y1, x2, y2, o = {}) {
  const w = Math.abs(x2 - x1), h = Math.abs(y2 - y1);
  s.addShape(pres.shapes.LINE, {
    x: Math.min(x1, x2), y: Math.min(y1, y2), w, h, flipH: x2 < x1, flipV: y2 < y1, objectName: id("ln"),
    line: { color: o.color || HEX.ink, width: o.width || 1.5, dashType: o.dash || "solid", endArrowType: o.noArrow ? undefined : "triangle" },
  });
}
function label(s, text, x, y, w, o = {}) {
  s.addText(text, { x, y, w, h: o.h || 0.28, fontSize: o.fs || 10, color: o.color || HEX.mute, italic: !!o.italic, align: o.align || "left", valign: "middle", margin: 0, isTextBox: true, objectName: id("note") });
}
function num(s, n, x, y, o = {}) {
  const d = o.d || 0.5;
  s.addShape(pres.shapes.OVAL, { x, y, w: d, h: d, fill: { color: o.fill || HEX.slate }, line: { color: o.fill || HEX.slate }, objectName: id("num") });
  s.addText(String(n), { x, y, w: d, h: d, align: "center", valign: "middle", fontSize: o.fs || 16, bold: true, color: HEX.white, margin: 0, isTextBox: true, objectName: id("numt") });
}
function body(s, items, x, y, w, h, fs = 15) {
  s.addText(items.map((t, i) => ({ text: t, options: { bullet: true, breakLine: i < items.length - 1 } })),
    { x, y, w, h, fontSize: fs, color: HEX.ink, valign: "top", paraSpaceAfter: 6, margin: 0, isTextBox: true, objectName: id("body") });
}
function content(title, section) {
  const s = pres.addSlide({ masterName: "CONTENT", sectionTitle: section });
  s.addText(title, { placeholder: "title" });
  return s;
}

// ======================================================================
// 1. Title
pres.addSection({ title: "Opening" });
{
  const s = pres.addSlide({ masterName: "DARK_TITLE", sectionTitle: "Opening" });
  s.addText("Conduit on AWS: one build, promoted by digest, deployed by one script", { placeholder: "title" });
  s.addText("Continuous delivery platform for the RealWorld app · Senior DevOps screening · December 2026", { placeholder: "body" });
  // motif: three slate circles = build, promote, deploy
  [["build", 0.8], ["promote", 2.55], ["deploy", 4.3]].forEach(([t, x], i) => {
    s.addShape(pres.shapes.OVAL, { x, y: 0.8, w: 0.55, h: 0.55, fill: { color: i === 2 ? HEX.red : HEX.slate }, line: { color: i === 2 ? HEX.red : HEX.slate }, objectName: id("motif") });
    s.addText(t, { x: x + 0.65, y: 0.8, w: 1.0, h: 0.55, fontSize: 14, color: HEX.white, valign: "middle", margin: 0, isTextBox: true, objectName: id("motift") });
  });
  s.addNotes("Open with the one-line idea: every commit is built once into an immutable image, that same digest is promoted from branch to main to a version tag, and a single script deploys it - identically from CI, from the Deploy workflow or from a laptop. Then: what was asked, how it is built, how it ships, how it stays safe, what broke and what I would do next, and a live demo.");
}

// 2. The brief vs delivered
{
  const s = content("The brief, item by item", "Opening");
  const H = (t) => ({ text: t, options: { bold: true, color: HEX.white, fill: { color: HEX.dark } } });
  const rows = [
    ["Tiered architecture", "Edge (CloudFront, WAF, S3) → app (ALB, ECS Fargate, private subnets) → data (RDS, isolated subnets)", "3 subnet tiers × 2 AZs, live on staging"],
    ["Provisioned as code", "OpenTofu: bootstrap + 6 layers + per-release service stack; one Dockerfile for api + tools", "CI plans every infra change"],
    ["Automated deploy + tests", "Push → test, build once, deploy, test staging; tag → version; one deploy.sh with rollback", "v1.1.0 green end to end, 11 Dec"],
    ["Bonus: perf regressions", "k6 + rolling-median p95 gate with a self-test; Angular bundle budgets", "built; gate switched off for now"],
    ["Backups at least daily", "Nightly pg_dump to S3, AWS Backup daily + monthly, RDS PITR, weekly restore proof", "restore verified: 235 users, 98 articles"],
    ["Logs for all tiers", "Edge, app, jobs, DB and network in CloudWatch Logs; ALB logs in S3; logs.sh + saved queries", "nothing lives only on a host"],
    ["Major cloud", "AWS, eu-north-1; CloudFront, WAF and ACM global", "live on CloudFront"],
    ["Historical metrics", "Per-route latency from logs, ECS, RDS + Performance Insights, CloudFront, WAF", "19-widget dashboard, 17 alarms"],
  ];
  s.addTable([
    [H("Requirement"), H("How it is met"), H("Evidence")],
    ...rows.map((r, i) => r.map((c, k) => ({ text: c, options: { fill: { color: i % 2 ? HEX.white : HEX.pale }, color: k === 2 ? HEX.slate : HEX.ink, bold: k === 0 } }))),
  ], { x: 0.6, y: 1.35, w: 12.1, colW: [2.55, 6.45, 3.1], fontSize: 13, rowH: [0.4, ...Array(8).fill(0.6)], valign: "middle", border: { type: "solid", pt: 0.5, color: HEX.line }, margin: 0.07, objectName: id("brief") });
  s.addNotes("This is the brief in its own words, each item mapped to what is built and to evidence I can show live. The bonus item is honest: the performance gate is built and has a self-test, but it is switched off on staging while the functional checks settle. Deliverables live in the repo: diagrams and this deck in architecture/, configuration in infra/terraform and ops/docker, runtime scripts in ops/scripts/runtime, backup scripts in ops/scripts/backup, CI/CD in .github/workflows and ops/scripts/ci and deploy.");
}

// 3. Key numbers
{
  const s = content("Numbers that describe the platform", "Opening");
  const stats = [
    ["6 + 1", "Terraform layers + a per-release service stack, each with its own state"],
    ["0", "AWS access keys in GitHub: four OIDC roles, one per job type"],
    ["1", "image per commit, promoted by digest; never rebuilt for main or a tag"],
    ["3", "automatic rollback guards: circuit breaker, 5xx alarm, p99 alarm"],
  ];
  stats.forEach(([n, t], i) => {
    const x = 0.6 + i * 3.1;
    s.addShape(pres.shapes.RECTANGLE, { x, y: 1.7, w: 2.85, h: 3.7, fill: { color: i === 0 ? HEX.dark : HEX.pale }, line: { color: i === 0 ? HEX.dark : HEX.pale }, objectName: id("card") });
    s.addText(n, { x: x + 0.25, y: 2.0, w: 2.4, h: 1.4, fontSize: 60, bold: true, fontFace: "Cambria", color: i === 0 ? HEX.white : HEX.red, valign: "middle", margin: 0, isTextBox: true, objectName: id("stat") });
    s.addText(t, { x: x + 0.25, y: 3.55, w: 2.4, h: 2.2, fontSize: 15, color: i === 0 ? HEX.white : HEX.ink, valign: "top", margin: 0, isTextBox: true, objectName: id("statt") });
  });
  label(s, "First fully green run: v1.1.0 on 11 Dec 2026 (branch → main → tag → Release).", 0.6, 5.75, 12, { fs: 14 });
  s.addNotes("Four numbers to anchor the talk. Six layers so a change touches only what it should; zero static credentials; one immutable image per commit so what was tested is what ships; three independent ways a bad release is rolled back without a human.");
}

// ======================================================================
pres.addSection({ title: "Architecture" });
{
  const s = pres.addSlide({ masterName: "SECTION", sectionTitle: "Architecture" });
  s.addText("Architecture", { placeholder: "title" });
  s.addText("Request path, security boundaries and the six Terraform layers", { placeholder: "body" });
  s.addNotes("Section: how the system is built.");
}

// 5. Runtime diagram: VPC = 2 AZ columns x 3 subnet tiers
{
  const s = content("Three subnet tiers per AZ; only CloudFront is public", "Architecture");
  const tint = { pub: "EAF2F6", app: "F5F8FA", data: "E3ECF0" };
  // edge
  box(s, 0.4, 3.75, 1.2, 0.8, "Users", "browser");
  box(s, 1.95, 3.3, 1.85, 1.7, "CloudFront", "WAF · CSP + HSTS · SPA rewrite · TLS", { stroke: HEX.red, bw: 2, fill: HEX.pale });
  line(s, 1.6, 4.15, 1.95, 4.15);
  box(s, 1.95, 1.55, 1.85, 0.8, "S3: SPA bucket", "private, OAC");
  line(s, 2.87, 3.3, 2.87, 2.35);
  label(s, "static", 2.95, 2.7, 0.8);
  // VPC frame
  s.addShape(pres.shapes.RECTANGLE, { x: 4.1, y: 1.35, w: 6.4, h: 5.65, fill: { type: "none" }, line: { color: HEX.slate, width: 1.5, dashType: "dash" }, objectName: id("vpc") });
  label(s, "VPC 10.20.0.0/16 · internet gateway · flow logs", 4.2, 1.38, 4.5, { color: HEX.slate, fs: 11 });
  // AZ headers
  label(s, "eu-north-1a", 5.6, 1.68, 2.3, { fs: 11, align: "center", color: HEX.ink });
  label(s, "eu-north-1b", 8.1, 1.68, 2.3, { fs: 11, align: "center", color: HEX.ink });
  // tiers
  const tiers = [
    ["pub", 1.98, 1.27, "Public", "10.20.0–1.0/24", "route → IGW"],
    ["app", 3.33, 1.6, "Private app", "10.20.10–11.0/24", "route → NAT"],
    ["data", 5.01, 1.85, "Data", "10.20.20–21.0/24", "no internet route"],
  ];
  tiers.forEach(([k, y, h, n, cidr, rt]) => {
    s.addShape(pres.shapes.RECTANGLE, { x: 4.2, y, w: 6.2, h, fill: { color: tint[k] }, line: { color: tint[k] }, objectName: id("tier") });
    s.addText([
      { text: n, options: { bold: true, fontSize: 12, color: HEX.slate, breakLine: true } },
      { text: cidr, options: { fontSize: 10, color: HEX.mute, breakLine: true } },
      { text: rt, options: { fontSize: 10, color: HEX.mute } },
    ], { x: 4.28, y: y + h - 0.85, w: 1.3, h: 0.8, valign: "bottom", margin: 0, isTextBox: true, objectName: id("tierl") });
  });
  // AZ divider
  s.addShape(pres.shapes.LINE, { x: 8.0, y: 1.98, w: 0, h: 4.88, line: { color: HEX.line, width: 1, dashType: "sysDot" }, objectName: id("azdiv") });
  // public: ALB spans both AZs, NAT in AZ a
  box(s, 5.7, 2.06, 4.5, 0.5, "Application LB (both AZs)", "SG: CloudFront prefix list only", { ts: 12, ss: 10 });
  box(s, 6.75, 2.66, 1.1, 0.5, "NAT", "egress", { ts: 12, ss: 10 });
  label(s, "prod: NAT per AZ", 8.2, 2.97, 1.9, { fs: 10, italic: true });
  line(s, 3.8, 3.6, 4.0, 3.6, { noArrow: true });
  line(s, 4.0, 3.6, 4.0, 2.31, { noArrow: true });
  line(s, 4.0, 2.31, 5.7, 2.31);
  label(s, "/api/*", 4.25, 2.02, 1.2, { fs: 10 });
  // app tier
  box(s, 5.7, 3.45, 1.0, 0.9, "API task", ":3000", { stroke: HEX.red, bw: 2, ts: 12, ss: 10 });
  box(s, 6.8, 3.45, 1.05, 0.9, "tools task", "migrate · backup", { ts: 12, ss: 10 });
  box(s, 8.45, 3.45, 1.5, 0.9, "API task", ":3000", { stroke: HEX.red, bw: 2, ts: 12, ss: 10 });
  line(s, 6.2, 2.56, 6.2, 3.45);
  line(s, 9.2, 2.56, 9.2, 3.45);
  line(s, 7.32, 3.45, 7.32, 3.16);
  // data tier
  box(s, 5.7, 5.15, 2.15, 0.8, "RDS PostgreSQL 16", "primary · KMS", { ts: 12, ss: 10 });
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 8.45, y: 5.95, w: 1.75, h: 0.7, rectRadius: 0.06, fill: { color: HEX.white }, line: { color: HEX.mute, width: 1, dashType: "dash" }, objectName: id("standby") });
  s.addText([{ text: "standby", options: { bold: true, fontSize: 11, color: HEX.mute, breakLine: true } }, { text: "prod: Multi-AZ", options: { fontSize: 10, color: HEX.mute } }],
    { x: 8.45, y: 5.95, w: 1.75, h: 0.7, align: "center", valign: "middle", margin: 0, isTextBox: true, objectName: id("standbyt") });
  line(s, 6.2, 4.35, 6.2, 5.15);
  line(s, 7.32, 4.35, 7.32, 5.15);
  line(s, 9.2, 4.35, 9.2, 5.55, { noArrow: true });
  line(s, 9.2, 5.55, 7.85, 5.55);
  label(s, "5432", 9.28, 4.75, 0.6, { fs: 10 });
  // managed services (outside the VPC)
  box(s, 10.8, 2.3, 2.1, 0.7, "ECR", "api · tools images", { ts: 12, ss: 10 });
  box(s, 10.8, 3.15, 2.1, 0.7, "Secrets · SSM", "DB + JWT · release", { ts: 12, ss: 10 });
  box(s, 10.8, 4.0, 2.1, 0.7, "S3 dumps + Backup", "nightly · vault lock", { ts: 12, ss: 10 });
  box(s, 10.8, 4.85, 2.1, 0.7, "CloudWatch → SNS", "logs · alarms · email", { stroke: HEX.red, bw: 2, ts: 12, ss: 10 });
  line(s, 7.85, 2.91, 10.8, 2.91);
  label(s, "egress via NAT: images, secrets, logs, dumps (HTTPS)", 10.8, 5.7, 2.2, { fs: 10, h: 0.5 });
  label(s, "Security groups chain: CloudFront → ALB → API :3000 → DB :5432 · tools → DB · nothing else reaches the data tier", 0.4, 7.07, 10.1, { fs: 11 });
  s.addNotes("Read the VPC as a grid: two availability zones side by side, three subnet tiers top to bottom. Public subnets hold only the load balancer and the NAT gateway, and the ALB security group admits only CloudFront's origin-facing addresses. Private app subnets hold the API tasks, one per AZ, and the one-off tools tasks; they reach AWS APIs through the NAT. Data subnets have no route to the internet at all; the database security group admits only the API and tools groups on 5432. Staging runs one NAT and a single-AZ database to save money; production config adds a NAT per AZ, VPC endpoints and a Multi-AZ standby.");
}

// 6. Layers
{
  const s = content("Six layers, applied bottom-up, each with its own state", "Architecture");
  const L = [
    ["service", "Per release: task definitions, ECS service + autoscaling, schedules, SSM bookkeeping", "deploy.sh only", HEX.red],
    ["operations", "Dashboard, SLO + capacity alarms, log metric filters, saved queries", "envs/<env>/operations", HEX.slate],
    ["entrypoint", "CloudFront, WAF, SPA bucket + OAC, security-headers policy", "envs/<env>/entrypoint", HEX.slate],
    ["cluster", "ECS cluster, ALB, task roles, JWT + origin secrets, deploy-guard alarms", "envs/<env>/cluster", HEX.slate],
    ["database", "RDS PostgreSQL 16, managed master secret, app-user secret, AWS Backup", "envs/<env>/database", HEX.slate],
    ["network", "VPC, public / private / DB subnets, NAT, flow logs, security groups", "envs/<env>/network", HEX.slate],
    ["foundation", "KMS key, SNS alerts + email, access-log bucket, domain settings", "envs/<env>/foundation", HEX.slate],
    ["bootstrap", "State bucket, ECR, artifacts bucket, GitHub OIDC provider + 4 roles", "local state, once", HEX.dark],
  ];
  L.forEach(([n, d, k, c], i) => {
    const y = 1.45 + i * 0.66;
    s.addShape(pres.shapes.RECTANGLE, { x: 0.6, y, w: 1.9, h: 0.56, fill: { color: c }, line: { color: c }, objectName: id("lyr") });
    s.addText(n, { x: 0.6, y, w: 1.9, h: 0.56, fontSize: 14, bold: true, color: HEX.white, align: "center", valign: "middle", margin: 0, isTextBox: true, objectName: id("lyrn") });
    s.addShape(pres.shapes.RECTANGLE, { x: 2.6, y, w: 10.1, h: 0.56, fill: { color: HEX.pale }, line: { color: HEX.pale }, objectName: id("lyrb") });
    s.addText(d, { x: 2.8, y, w: 7.2, h: 0.56, fontSize: 13, color: HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("lyrd") });
    s.addText(k, { x: 10.1, y, w: 2.5, h: 0.56, fontSize: 11, color: HEX.mute, align: "right", valign: "middle", margin: 0, isTextBox: true, objectName: id("lyrk") });
  });
  label(s, "Higher layers read lower ones through remote state · config next to each layer (common.yaml + staging.yml / prod.yml) · one workspace per environment", 0.6, 6.85, 11.5, { fs: 11 });
  s.addNotes("Why layers: blast radius and speed. Changing a WAF rule plans only the entrypoint layer, not the database. Each layer keeps its own state and its own config files, so a change to one layer's settings cannot touch another. Bootstrap is the only thing applied from a laptop, once: state bucket, ECR and the OIDC roles. The service stack is never applied by hand - only by deploy.sh, because it carries the release.");
}

// ======================================================================
pres.addSection({ title: "Delivery" });
{
  const s = pres.addSlide({ masterName: "SECTION", sectionTitle: "Delivery" });
  s.addText("Delivery pipeline", { placeholder: "title" });
  s.addText("Thirteen GitHub Actions workflows, four reusable building blocks, one deploy script", { placeholder: "body" });
  s.addNotes("Section: how a change gets to users.");
}

// 8. Workflow map
{
  const s = content("Each Git event starts exactly one path", "Delivery");
  const lanes = [
    ["push to a branch", [["Tests", "backend · frontend · API · IaC"], ["Publish", "images → ECR · SPA → S3"], ["deploy-env", "→ staging", 1], ["staging-tests", "API flow · Playwright", 1]]],
    ["push touching infra", [["Detect changes", "layer + env from paths"], ["Plan", "per layer × env, read-only"]]],
    ["pull request", [["Migrations", "expand-only vs main"]], "other jobs skip: the push run already tested this commit"],
    ["merge to main", [["release-artifacts", "reuse build by tree hash", 1]], "same code, same image: only adds tags"],
    ["tag vX.Y.Z", [["Check", "semver, commit on main"], ["release-artifacts", "ensure build exists", 1], ["Version", "ECR tag + GitHub Release"]]],
    ["manual: Deploy", [["Choose tag", "env · rollback box"], ["deploy-env", "staging | production", 1], ["staging-tests", "staging only", 1]]],
    ["manual: Infrastructure", [["Guard", "main only, confirm"], ["infra-layer × 6", "plan | apply | destroy", 1]]],
  ];
  lanes.forEach(([name, boxes, note], i) => {
    const y = 1.4 + i * 0.78;
    s.addText(name, { x: 0.6, y, w: 2.3, h: 0.62, fontSize: 13, bold: true, color: HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("lane") });
    boxes.forEach(([t, sub, reuse], j) => {
      const x = 3.0 + j * 2.45;
      box(s, x, y, 2.15, 0.62, t, sub, { fill: reuse ? HEX.pale : HEX.white, stroke: reuse ? HEX.slate : HEX.ink, bw: reuse ? 2 : 1.25, ts: 12, ss: 10 });
      if (j > 0) line(s, x - 0.3, y + 0.31, x, y + 0.31);
    });
    if (note) label(s, note, 3.0 + boxes.length * 2.45, y + 0.17, 12.7 - (3.0 + boxes.length * 2.45), { fs: 11, italic: true });
  });
  label(s, "Slate = reusable workflow (workflow_call). Scheduled: dependency report (Mon), CodeQL (weekly), synthetic probe (15 min, when enabled).", 0.6, 6.88, 11.6, { fs: 11 });
  s.addNotes("Every event has one path. A branch push takes the commit all the way to staging and tests it there. Infra changes get a plan for just the changed layers and environments. A PR only runs the migration safety check - the push run already covers the commit, so we do not pay twice. Main and tags never rebuild; they promote. Production is only reachable from the manual Deploy workflow, behind a GitHub environment. deploy-env and staging-tests are shared, so staging and production are deployed by the same steps.");
}

// 9. Promotion
{
  const s = content("Build once, then only add tags to the same digest", "Delivery");
  const st = [
    ["Branch push", "build api + tools", "tags: <sha>, short, tree-<hash>"],
    ["Merge to main", "match tree hash", "add the main commit's tags"],
    ["Tag v1.1.0", "check: on main", "add tag v1.1.0, GitHub Release"],
    ["Deploy", "resolve tag → digest", "pin sha256 digest per env"],
  ];
  st.forEach(([t, a, b], i) => {
    const x = 0.6 + i * 3.15;
    s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y: 1.8, w: 2.75, h: 2.4, rectRadius: 0.08, fill: { color: i === 3 ? HEX.dark : HEX.pale }, line: { color: i === 3 ? HEX.dark : HEX.pale }, objectName: id("stage") });
    num(s, i + 1, x + 0.25, 2.0, { fill: i === 3 ? HEX.red : HEX.slate });
    s.addText([
      { text: t, options: { bold: true, fontSize: 18, breakLine: true } },
      { text: a, options: { fontSize: 14, breakLine: true } },
      { text: b, options: { fontSize: 13 } },
    ], { x: x + 0.25, y: 2.65, w: 2.35, h: 1.45, color: i === 3 ? HEX.white : HEX.ink, valign: "top", paraSpaceAfter: 4, margin: 0, isTextBox: true, objectName: id("stagt") });
    if (i < 3) line(s, x + 2.78, 3.0, x + 3.12, 3.0, { color: HEX.slate, width: 2 });
  });
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 0.6, y: 4.65, w: 12.1, h: 0.9, rectRadius: 0.08, fill: { color: HEX.white }, line: { color: HEX.red, width: 2 }, objectName: id("digest") });
  s.addText([
    { text: "One digest end to end  ", options: { bold: true, color: HEX.red } },
    { text: "conduit/api@sha256:…  — ECR tags are immutable, so a version can never be re-pointed to other code", options: { color: HEX.ink } },
  ], { x: 0.85, y: 4.65, w: 11.7, h: 0.9, fontSize: 15, valign: "middle", margin: 0, isTextBox: true, objectName: id("digt") });
  body(s, [
    "Main reuses the branch build when the tree hash matches: merging costs seconds, not a rebuild",
    "The frontend follows the same rule: one tarball per commit in the artifacts bucket, copied per environment",
  ], 0.6, 5.85, 12.1, 1.0, 14);
  s.addNotes("The key property: what you tested on staging is byte-for-byte what reaches production. The merge commit on main has a different SHA but the same git tree, so the pipeline finds the image by its tree tag and just adds tags. A version tag adds one more tag. Deploys pin the sha256 digest, not a tag. Immutable tags mean v1.1.0 can never silently change.");
}

// 10. One deploy
{
  const s = content("One deploy: eight idempotent steps, then rollback", "Delivery");
  const steps = [
    ["Resolve", "sha → image digests"],
    ["Platform check", "6 layers applied?"],
    ["Snapshot", "production only"],
    ["Migrate or skip", "skip if schema unchanged"],
    ["Roll out API", "rolling, 100% healthy min"],
    ["Frontend", "S3 copy, index last"],
    ["Smoke test", "11 checks incl. version"],
    ["Record", "SSM current / previous"],
  ];
  steps.forEach(([t, d], i) => {
    const col = i % 4, row = Math.floor(i / 4);
    const x = 0.6 + col * 3.15, y = 1.75 + row * 1.45;
    num(s, i + 1, x, y, {});
    s.addText([{ text: t, options: { bold: true, fontSize: 16, breakLine: true } }, { text: d, options: { fontSize: 13, color: HEX.mute } }],
      { x: x + 0.65, y: y - 0.05, w: 2.3, h: 1.0, color: HEX.ink, valign: "top", margin: 0, isTextBox: true, objectName: id("stp") });
  });
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 0.6, y: 4.75, w: 12.1, h: 1.6, rectRadius: 0.08, fill: { color: HEX.pale }, line: { color: HEX.red, width: 2 }, objectName: id("fail") });
  num(s, "!", 0.85, 5.3, { fill: HEX.red });
  s.addText([
    { text: "On any failure: ", options: { bold: true } },
    { text: "re-apply the previous release, backend and frontend, and smoke-test it. During the rollout ECS itself rolls back on the circuit breaker or the 5xx / p99 alarms. A manual rollback is the Deploy workflow with one box ticked: same script, no migration.", options: {} },
  ], { x: 1.55, y: 4.85, w: 10.95, h: 1.4, fontSize: 16, color: HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("failt") });
  s.addNotes("ops/scripts/deploy/deploy.sh is the single entry point - CI, the Deploy workflow and a laptop all call it, which is how I deployed the avatar fix from my Mac without a commit. Every step is idempotent. The smoke test checks the SPA, deep links, API reads from the DB, real 404s, security headers, that the ALB refuses direct access, and that every sampled response reports the new release.");
}

// ======================================================================
// Tests + perf gate
{
  const s = content("Tests at every stage, and a gate for slowdowns", "Delivery");
  const stages = [
    ["Push / PR", ["unit tests, lint, audit", "bundle budgets", "IaC + shell + workflow lint", "migrations expand-only"]],
    ["Release images", ["Hurl core flow on the real images (blocking)", "API runs as least-privilege role", "full spec suite (report)"]],
    ["Deploy", ["smoke test SPA + API", "ECS circuit breaker", "5xx and p99 alarms", "→ automatic rollback"]],
    ["Staging", ["Hurl core flow (blocking)", "Playwright e2e (report)", "k6 load + perf gate"]],
    ["Production", ["same smoke test", "synthetic probe every 15 min"]],
  ];
  stages.forEach(([t, items], i) => {
    const x = 0.6 + i * 2.45, w = 2.2;
    s.addShape(pres.shapes.RECTANGLE, { x, y: 1.4, w, h: 2.45, fill: { color: i === 2 ? HEX.dark : HEX.pale }, line: { color: i === 2 ? HEX.dark : HEX.pale }, objectName: id("st") });
    s.addText(t, { x: x + 0.15, y: 1.5, w: w - 0.3, h: 0.45, fontSize: 16, bold: true, color: i === 2 ? HEX.white : HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("stt") });
    s.addText(items.map((x2, k) => ({ text: x2, options: { bullet: true, breakLine: k < items.length - 1 } })),
      { x: x + 0.15, y: 2.0, w: w - 0.25, h: 2.05, fontSize: 12, color: i === 2 ? HEX.white : HEX.ink, valign: "top", paraSpaceAfter: 4, margin: 0, isTextBox: true, objectName: id("stb") });
    if (i < 4) line(s, x + w + 0.02, 2.78, x + 2.43, 2.78, { color: HEX.mute });
  });

  s.addText("Performance-regression gate (k6)", { x: 0.6, y: 4.2, w: 6, h: 0.45, fontSize: 18, bold: true, color: HEX.red, valign: "middle", margin: 0, isTextBox: true, objectName: id("pg") });
  const rule = [
    ["Baseline", "median p95 per endpoint of the last runs, stored in S3"],
    ["Fail when", "p95 > baseline +20 % and more than +25 ms, or errors +0.5 pt"],
    ["Clean history", "a regressed run is never added to the baseline"],
  ];
  rule.forEach(([k, v], i) => {
    s.addText([{ text: k + "  ", options: { bold: true } }, { text: v, options: { color: HEX.mute } }],
      { x: 0.6, y: 4.75 + i * 0.5, w: 6.6, h: 0.45, fontSize: 14, color: HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("pr") });
  });
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 7.6, y: 4.3, w: 5.1, h: 1.6, rectRadius: 0.06, fill: { color: HEX.white }, line: { color: HEX.red, width: 1.5 }, objectName: id("selft") });
  s.addText([
    { text: "Self-test proves the gate works", options: { bold: true, fontSize: 15, breakLine: true } },
    { text: "3 healthy runs build a baseline → a 4th passes → /api/articles made +80 ms slower must fail and be named → it stays out of the baseline", options: { fontSize: 12, color: HEX.mute, breakLine: true } },
    { text: "Status: built; switched off on staging (PERF_ENABLED)", options: { fontSize: 12, bold: true, color: HEX.red } },
  ], { x: 7.8, y: 4.4, w: 4.75, h: 1.4, color: HEX.ink, valign: "top", paraSpaceAfter: 6, margin: 0, isTextBox: true, objectName: id("selftt") });
  s.addNotes("Tests run where they are cheapest first: unit and lint on every push, then the API contract tests against the exact images that will ship, running as the least-privilege database role. The deploy has its own smoke test and ECS guards that roll back on their own. On staging the core API flow blocks; the full RealWorld spec and Playwright run report-only because the vendored app predates parts of the spec. The performance gate compares against a rolling median rather than a fixed number, so it follows legitimate change but catches a step regression; the self-test injects an 80 ms slowdown and the gate must catch it. It is built and switched off on staging for now while functional checks settle.");
}

pres.addSection({ title: "Safety" });
{
  const s = content("Database changes are the risky part, so they get three nets", "Safety");
  const cols = [
    ["Expand-only migrations", ["Old and new API run side by side during a rolling deploy", "PR check blocks DROP, RENAME, type changes, SET NOT NULL", "Contract steps need an explicit, reviewed marker"]],
    ["Migrate only when needed", ["Fingerprint = git ids of migrations + roles.sql", "Same fingerprint as last migrated release → skip the task", "Saves ~2.5–4 min per deploy; a force flag overrides it"]],
    ["Backups that are proven", ["Nightly pg_dump to S3 + AWS Backup with vault lock", "Restore verified into a scratch DB twice a week", "Last run: dump in 9 s, restore checked 235 users, 98 articles"]],
  ];
  cols.forEach(([t, items], i) => {
    const x = 0.6 + i * 4.1;
    s.addShape(pres.shapes.RECTANGLE, { x, y: 1.5, w: 3.8, h: 5.0, fill: { color: i === 2 ? HEX.dark : HEX.pale }, line: { color: i === 2 ? HEX.dark : HEX.pale }, objectName: id("col") });
    num(s, i + 1, x + 0.3, 1.8, { fill: i === 2 ? HEX.red : HEX.slate });
    s.addText(t, { x: x + 0.3, y: 2.45, w: 3.2, h: 0.8, fontSize: 19, bold: true, color: i === 2 ? HEX.white : HEX.ink, valign: "top", margin: 0, isTextBox: true, objectName: id("colt") });
    s.addText(items.map((x2, k) => ({ text: x2, options: { bullet: true, breakLine: k < items.length - 1 } })),
      { x: x + 0.3, y: 3.35, w: 3.25, h: 3.0, fontSize: 14, color: i === 2 ? HEX.white : HEX.ink, valign: "top", paraSpaceAfter: 8, margin: 0, isTextBox: true, objectName: id("colb") });
  });
  s.addNotes("Schema changes are where rolling deploys usually break: for a minute the old and new code share one database. So migrations must be expand-only - add, never remove or rename in the same release - and a PR check enforces it. The deploy skips the migration task when nothing schema-related changed. And backups are not trusted until restored: the verify job restores the latest dump into a scratch database and counts rows. These numbers are from the run on staging on 11 December.");
}

// 12. Security + ops
{
  const s = content("Security and operations are built in", "Safety");
  const sec = [
    ["OIDC roles", "plan (read-only) · build · staging · production; trust scoped to repo, branches, v* tags"],
    ["Least privilege", "API as conduit_app (rows only); owner role only in the tools image"],
    ["Edge", "WAF managed rules + per-IP and auth rate limits; strict CSP, HSTS"],
    ["Supply chain", "immutable, scanned image tags; SBOM per release; CodeQL weekly"],
  ];
  const ops = [
    ["Alarms → email", "5xx rate, p99 latency, DB connections + memory, missed backups"],
    ["Dashboard", "one CloudWatch dashboard per environment, saved Logs Insights queries"],
    ["Runtime scripts", "status · logs · scale · run-job · rollback · stop / start"],
    ["Cost control", "staging ≈ $3.4 / day on Fargate Spot; stop.sh --stop-db overnight"],
  ];
  [[sec, "Security", 0.6, HEX.slate], [ops, "Operations", 6.85, HEX.red]].forEach(([list, head, x, c]) => {
    s.addText(head, { x, y: 1.45, w: 5.85, h: 0.55, fontSize: 22, bold: true, color: c, valign: "middle", margin: 0, isTextBox: true, objectName: id("h") });
    list.forEach(([k, v], i) => {
      const y = 2.15 + i * 1.12;
      s.addShape(pres.shapes.OVAL, { x, y: y + 0.08, w: 0.32, h: 0.32, fill: { color: c }, line: { color: c }, objectName: id("dot") });
      s.addText([{ text: k, options: { bold: true, fontSize: 16, breakLine: true } }, { text: v, options: { fontSize: 13, color: HEX.mute } }],
        { x: x + 0.5, y, w: 5.3, h: 1.0, color: HEX.ink, valign: "top", margin: 0, isTextBox: true, objectName: id("it") });
    });
  });
  s.addNotes("Security: no long-lived credentials anywhere; each job assumes only the role it needs. The edge does the heavy lifting: WAF, rate limits on auth endpoints, strict CSP. Operations: alarms go to an SNS email topic; runtime scripts cover day-two tasks; staging is stopped overnight to stay inside the budget.");
}

// Logs + metrics
{
  const s = content("Logs for every tier, metrics to find the bottleneck", "Safety");
  s.addText("Where the logs go", { x: 0.6, y: 1.4, w: 5.9, h: 0.45, fontSize: 18, bold: true, color: HEX.slate, valign: "middle", margin: 0, isTextBox: true, objectName: id("lh") });
  const tiers = [
    ["Edge", "CloudFront access logs, WAF decisions"],
    ["Load balancer", "ALB access logs → S3 (60 days)"],
    ["App", "API JSON logs with request id, ECS service events"],
    ["Jobs", "migrations, backups, restore proofs"],
    ["Data", "PostgreSQL + upgrade logs, Performance Insights"],
    ["Network", "VPC flow logs"],
  ];
  tiers.forEach(([k, v], i) => {
    const y = 1.95 + i * 0.6;
    s.addShape(pres.shapes.RECTANGLE, { x: 0.6, y, w: 1.75, h: 0.5, fill: { color: HEX.pale }, line: { color: HEX.pale }, objectName: id("tier") });
    s.addText(k, { x: 0.7, y, w: 1.6, h: 0.5, fontSize: 13, bold: true, color: HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("tierk") });
    s.addText(v, { x: 2.5, y, w: 4.0, h: 0.5, fontSize: 13, color: HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("tierv") });
  });
  s.addText([
    { text: "CloudWatch Logs, 30 days · ", options: { bold: true } },
    { text: "logs.sh tails any of them; 7 saved queries: slow routes, errors, trace a request, slow queries, auth failures, ops jobs, WAF blocks", options: { color: HEX.mute } },
  ], { x: 0.6, y: 5.65, w: 5.9, h: 0.85, fontSize: 12, color: HEX.ink, valign: "top", margin: 0, isTextBox: true, objectName: id("lq") });

  s.addText("Finding a bottleneck", { x: 7.0, y: 1.4, w: 5.7, h: 0.45, fontSize: 18, bold: true, color: HEX.red, valign: "middle", margin: 0, isTextBox: true, objectName: id("mh") });
  const chain = [
    ["CloudFront", "requests, 4xx / 5xx rate"],
    ["ALB", "target response time, 5xx"],
    ["API", "p50 / p95 / p99 per route, from the logs"],
    ["ECS tasks", "CPU, memory, Node.js event loop"],
    ["RDS", "DB load, slow queries, Performance Insights"],
  ];
  chain.forEach(([k, v], i) => {
    const y = 1.95 + i * 0.85;
    box(s, 7.0, y, 5.7, 0.62, k, v, { stroke: i === 2 ? HEX.red : HEX.slate, ts: 13, ss: 11 });
    if (i < 4) line(s, 9.85, y + 0.62, 9.85, y + 0.85, { color: HEX.mute });
  });
  label(s, "One dashboard per environment (19 widgets, deploy markers) · 17 alarms → email", 7.0, 6.25, 5.7, { fs: 11, italic: true });
  s.addNotes("Fargate has no hosts to log into, so everything goes to CloudWatch Logs by design: edge, load balancer, application, one-off jobs, database and network. Logs keep 30 days; ALB logs go to S3 for 60. The saved Logs Insights queries are the starting points for an incident. For a slow page, follow the request down: CloudFront, then the ALB target time, then the per-route latency metric built from the API's own logs, which names the slow endpoint, then task CPU and memory, then the database through Performance Insights. Deployments are marked on the dashboard so a regression lines up with a release.");
}

// ======================================================================
pres.addSection({ title: "Lessons" });
{
  const s = content("Real failures found on the way, and the fix for each", "Lessons");
  const rows = [
    ["Migration: permission denied to alter role", "PostgreSQL 16 on RDS: only a true superuser may set NOSUPERUSER", "Dropped the redundant clause; tested on PG16 as non-superuser"],
    ["First deploy failed its smoke test", "SPA checked before the frontend was published", "deploy.sh publishes the frontend before smoke + restores it on rollback"],
    ["Page rendered without CSS", "Angular critical-CSS uses an inline onload; our CSP blocks it", "Kept the strict CSP, turned off inlineCritical"],
    ["Broken avatars", "DB default pointed at api.realworld.io, now gone", "image = null per spec; expand-safe migration"],
    ["Release job hung on login", "OIDC trust allowed branches, not tags", "Build role trusts refs/tags/v*"],
  ];
  s.addTable([
    [{ text: "Symptom", options: { bold: true, color: HEX.white, fill: { color: HEX.dark } } }, { text: "Root cause", options: { bold: true, color: HEX.white, fill: { color: HEX.dark } } }, { text: "Fix", options: { bold: true, color: HEX.white, fill: { color: HEX.dark } } }],
    ...rows.map((r, i) => r.map((c) => ({ text: c, options: { fill: { color: i % 2 ? HEX.white : HEX.pale }, color: HEX.ink } }))),
  ], { x: 0.6, y: 1.45, w: 12.1, colW: [3.6, 4.25, 4.25], fontSize: 14, rowH: 0.92, valign: "middle", border: { type: "solid", pt: 0.5, color: HEX.line }, margin: 0.08, objectName: id("tbl") });
  s.addNotes("This is the most honest slide: every one of these happened while deploying for real, and each fix was tested before shipping - the role fix on a local PostgreSQL 16 with a non-superuser, the avatar migration with prisma migrate diff. The pattern: fix the cause, keep the safety control (the CSP stayed strict), and make the pipeline catch it next time.");
}

// 15. Next steps
{
  const s = content("What I would do next", "Lessons");
  const items = [
    ["Production sized for the budget", "smaller prod config, required reviewer on the GitHub environment"],
    ["Turn the load gate back on", "k6 with a rolling p95 baseline, on hold while functional checks settle"],
    ["Close the spec gaps", "vendored app predates the RealWorld spec: Playwright 90/124 pass"],
    ["Faster, safer rollouts", "CodeDeploy blue/green or a shorter alarm watch window"],
    ["Service Connect when it pays", "only once there is service-to-service traffic"],
    ["Cost guard-rails", "AWS Budgets alert, scheduled stop/start (ECR lifecycle: done)"],
  ];
  items.forEach(([t, d], i) => {
    const col = i % 3, row = Math.floor(i / 3);
    const x = 0.6 + col * 4.1, y = 1.55 + row * 2.75;
    s.addShape(pres.shapes.RECTANGLE, { x, y, w: 3.8, h: 2.5, fill: { color: HEX.pale }, line: { color: HEX.pale }, objectName: id("nx") });
    num(s, i + 1, x + 0.3, y + 0.3, { fill: i === 0 ? HEX.red : HEX.slate });
    s.addText([{ text: t, options: { bold: true, fontSize: 17, breakLine: true } }, { text: d, options: { fontSize: 14, color: HEX.mute } }],
      { x: x + 0.3, y: y + 0.95, w: 3.25, h: 1.25, color: HEX.ink, valign: "top", paraSpaceAfter: 4, margin: 0, isTextBox: true, objectName: id("nxt") });
  });
  s.addNotes("Prioritised. Production first, sized for the budget and gated by a reviewer. Then the performance gate. The spec suites run report-only today because the vendored app predates parts of the spec; closing those gaps is application work. Blue/green would remove the ECS watch window from the deploy time.");
}


// ======================================================================
pres.addSection({ title: "Evolution" });
{
  const s = content("If traffic grows: how the platform evolves", "Evolution");
  const H = (t) => ({ text: t, options: { bold: true, color: HEX.white, fill: { color: HEX.dark } } });
  const rows = [
    ["Compute", "ECS Fargate, 2 tasks (Spot in staging)", "EKS + Karpenter on Graviton nodes, HPA per service", "many services, steady high load, K8s ecosystem needed"],
    ["Commitment", "on-demand + Spot", "1-yr / 3-yr Savings Plans or RIs on the baseline, Spot for bursts", "usage predictable for a year; Compute SPs cover Fargate too"],
    ["Delivery", "GitHub Actions pushes each deploy", "GitOps: Argo CD syncs a manifests repo; Argo Rollouts canary", "on EKS, several teams or clusters, drift must be visible"],
    ["Observability", "CloudWatch alarms, dashboard, logs", "OpenTelemetry → Prometheus + Grafana, Loki or OpenSearch/Kibana, traces", "several services; tracing and SLOs needed"],
    ["Edge security", "AWS WAF managed rules + rate limits", "Cloudflare as the single edge: WAF, bot management, DDoS, CDN", "bot or DDoS pressure; origin locked by Tunnel / mTLS"],
    ["Database", "one RDS instance (Multi-AZ in prod)", "Aurora PostgreSQL + read replicas, RDS Proxy for pooling", "read-heavy traffic, connection count grows with tasks"],
  ];
  s.addTable([
    [H("Area"), H("Today"), H("At scale"), H("Worth it when")],
    ...rows.map((r, i) => r.map((c, k) => ({ text: c, options: { fill: { color: i % 2 ? HEX.white : HEX.pale }, color: HEX.ink, bold: k === 0 } }))),
  ], { x: 0.6, y: 1.4, w: 12.1, colW: [1.75, 2.85, 4.1, 3.4], fontSize: 13, rowH: [0.42, 0.78, 0.78, 0.78, 0.78, 0.78, 0.78], valign: "middle", border: { type: "solid", pt: 0.5, color: HEX.line }, margin: 0.07, objectName: id("evo") });
  s.addNotes("The current design is sized for one service and a small budget, and each piece has a clear upgrade path once traffic justifies it. EKS adds a control-plane fee (about $73 a month per cluster) and operational work, so it pays off with many services or sustained load; Karpenter keeps nodes right-sized. Commitments: 1- or 3-year Savings Plans or Reserved Instances on the steady baseline, Spot for the bursts - and Compute Savings Plans also apply to Fargate, so we can save without changing platform. GitOps with Argo CD makes the cluster state a reviewed Git repo, and Argo Rollouts gives canaries. Observability moves to OpenTelemetry with Grafana dashboards, or OpenSearch with Kibana for logs. Cloudflare would replace both WAF and CDN - I would not stack two CDNs - and the origin would only accept Cloudflare through a Tunnel or authenticated origin pulls. Aurora with read replicas and RDS Proxy handle read load and connection counts.");
}

{
  const s = content("Next step: split the app and infrastructure repositories", "Evolution");
  const repo = (x, title, sub, items, stroke) => {
    s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y: 2.35, w: 4.2, h: 2.75, rectRadius: 0.06, fill: { color: HEX.pale }, line: { color: stroke, width: 1.5 }, objectName: id("repo") });
    s.addText([{ text: title, options: { bold: true, fontSize: 17, breakLine: true } }, { text: sub, options: { fontSize: 11, color: HEX.mute } }],
      { x: x + 0.25, y: 2.45, w: 3.7, h: 0.75, color: HEX.ink, valign: "middle", margin: 0, isTextBox: true, objectName: id("rt") });
    s.addText(items.map((t, k) => ({ text: t, options: { bullet: true, breakLine: k < items.length - 1 } })),
      { x: x + 0.25, y: 3.3, w: 3.75, h: 2.2, fontSize: 13, color: HEX.ink, valign: "top", paraSpaceAfter: 5, margin: 0, isTextBox: true, objectName: id("rb") });
  };
  repo(0.6, "app repo", "apps/ · ops/docker · ops/db · specs/", ["tests on every push", "builds api + tools images (tag = sha)", "writes a release manifest: digests, schema fingerprint, frontend path", "proposes the release to staging"], HEX.slate);
  repo(8.5, "infra repo", "infra/terraform · ops/scripts · deploy workflows", ["versions/staging.yml, versions/production.yml = what runs where", "a change there → deploy.sh <env> <sha>", "terraform changes → plan / apply layers", "OIDC roles: plan · staging · production"], HEX.red);
  box(s, 5.25, 2.65, 2.8, 0.85, "ECR + release manifest", "images by digest", { stroke: HEX.slate, ts: 13, ss: 11 });
  box(s, 5.25, 4.25, 2.8, 0.85, "PR: bump versions/staging.yml", "repository_dispatch", { stroke: HEX.red, ts: 13, ss: 11 });
  line(s, 4.8, 3.07, 5.25, 3.07); line(s, 8.05, 3.07, 8.5, 3.07);
  line(s, 4.8, 4.67, 5.25, 4.67); line(s, 8.05, 4.67, 8.5, 4.67);
  label(s, "reads", 8.0, 2.75, 0.5, { align: "center", fs: 10 });
  s.addNotes("Today app and infrastructure share one repo, and the deploy uses that: the migration-skip fingerprint is read from the app's git tree at the release commit. Splitting is the natural next step once more than one team or service is involved. The app repo builds and publishes images plus a small release manifest - digests, schema fingerprint, frontend path. The infra repo owns versions files per environment; a change there deploys that release with the same deploy.sh. That versions file is exactly what Argo CD would watch later. The price is two pipelines and ordered PRs for changes that touch both sides, so I kept one repo for this task, where the brief asks for a single repository.");
}

{
  const s = content("The CDN can carry more of the load", "Evolution");
  box(s, 0.6, 3.05, 1.3, 0.9, "Users", "browser");
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 2.35, y: 1.75, w: 1.85, h: 3.5, rectRadius: 0.06, fill: { color: HEX.pale }, line: { color: HEX.slate, width: 1.5 }, objectName: id("cf") });
  s.addText([{ text: "CloudFront", options: { bold: true, fontSize: 14, breakLine: true } }, { text: "WAF · HTTP/3 · cache", options: { fontSize: 11, color: HEX.mute } }],
    { x: 2.4, y: 1.95, w: 1.75, h: 0.8, align: "center", valign: "middle", color: HEX.ink, margin: 0, isTextBox: true, objectName: id("cft") });
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 2.55, y: 3.95, w: 1.45, h: 0.55, rectRadius: 0.06, fill: { color: HEX.red }, line: { color: HEX.red }, objectName: id("os") });
  s.addText("Origin Shield", { x: 2.55, y: 3.95, w: 1.45, h: 0.55, align: "center", valign: "middle", fontSize: 12, bold: true, color: HEX.white, margin: 0, isTextBox: true, objectName: id("ost") });
  line(s, 1.9, 3.5, 2.35, 3.5);
  box(s, 4.85, 1.6, 1.75, 0.75, "S3 SPA", "primary region");
  box(s, 4.85, 2.65, 1.75, 0.75, "S3 replica", "failover region", { dash: "dash", stroke: HEX.mute });
  box(s, 4.85, 3.85, 1.75, 0.75, "Internal ALB", "VPC origin", { stroke: HEX.red });
  box(s, 4.85, 5.1, 1.75, 0.75, "ECS API", "private subnets");
  line(s, 4.2, 1.98, 4.85, 1.98);
  line(s, 4.2, 3.02, 4.85, 3.02, { dash: "dash", color: HEX.mute });
  line(s, 4.2, 4.22, 4.85, 4.22, { color: HEX.red });
  line(s, 5.72, 4.6, 5.72, 5.1);
  label(s, "origin group: switch on 5xx", 4.85, 2.35, 2.2, { italic: true });

  const items = [
    ["Cache anonymous API reads", "GET /api/articles and /api/tags, 30–60 s TTL; Authorization in the cache key, so signed-in users still reach the API"],
    ["Origin Shield", "one regional cache layer in front of the origins: fewer requests reach S3 and the ALB"],
    ["VPC origin", "the ALB becomes internal; no public load balancer left (replaces prefix list + secret header)"],
    ["Origin failover", "SPA bucket replicated to a second region; the origin group switches on errors"],
    ["Safer CDN changes", "continuous deployment sends a share of traffic to a staging distribution; real-time logs feed monitoring"],
  ];
  items.forEach(([k, v], i) => {
    const y = 1.45 + i * 0.97;
    s.addShape(pres.shapes.OVAL, { x: 7.1, y: y + 0.06, w: 0.3, h: 0.3, fill: { color: i === 0 ? HEX.red : HEX.slate }, line: { color: i === 0 ? HEX.red : HEX.slate }, objectName: id("cdot") });
    s.addText([{ text: k, options: { bold: true, fontSize: 15, breakLine: true } }, { text: v, options: { fontSize: 12, color: HEX.mute } }],
      { x: 7.6, y, w: 5.1, h: 0.92, color: HEX.ink, valign: "top", margin: 0, isTextBox: true, objectName: id("ci") });
  });
  label(s, "Already on: HTTP/3, Brotli/gzip, long-lived cache for hashed assets, security headers policy, WAF, secret origin header", 0.6, 6.35, 12.1, { fs: 11, italic: true });
  s.addNotes("The CDN today serves the SPA with long-lived caching and passes the API through uncached. The biggest win is caching anonymous reads - the article list and tags are the same for every visitor - with a short TTL; including Authorization in the cache key keeps signed-in traffic correct. Origin Shield collapses requests from all edge locations into one regional cache. VPC origins let CloudFront reach an internal ALB, so the load balancer has no public address at all. An origin group with a replicated bucket keeps the SPA up if a region has trouble. CloudFront continuous deployment lets us canary CDN config changes. If we moved to Cloudflare, these same ideas map to its cache rules, Tiered Cache and Tunnel.");
}

// 16. Demo + close
pres.addSection({ title: "Demo" });
{
  const s = pres.addSlide({ masterName: "DARK_TITLE", sectionTitle: "Demo" });
  s.addText("Live demo", { placeholder: "title" });
  s.addText("Push a change → CI deploys to staging → tag a version → Deploy workflow → rollback with one tick", { placeholder: "body" });
  ["push", "staging", "tag", "deploy", "rollback"].forEach((t, i) => {
    const x = 0.8 + i * 2.4;
    s.addShape(pres.shapes.OVAL, { x, y: 0.85, w: 0.5, h: 0.5, fill: { color: i === 4 ? HEX.red : HEX.slate }, line: { color: i === 4 ? HEX.red : HEX.slate }, objectName: id("demo") });
    s.addText(t, { x: x + 0.6, y: 0.85, w: 1.6, h: 0.5, fontSize: 14, color: HEX.white, valign: "middle", margin: 0, isTextBox: true, objectName: id("demot") });
  });
  s.addNotes("Demo plan, about 10 minutes. 1) Show the site on CloudFront. 2) Push a small change on a branch; open Actions and follow tests, publish, deploy-env, staging tests. 3) Show the Release run for the tag and the ECR image carrying the version tag. 4) Run Deploy for the tag; show the summary. 5) Run Deploy with rollback ticked; show SSM current/previous. Backup plan if GitHub is slow: run deploy.sh from the laptop - same script.");
}

(async () => {
  await pres.writeFile({ fileName: OUT });
  await applyTheme(OUT, THEME);
  console.log("wrote", OUT);
})();

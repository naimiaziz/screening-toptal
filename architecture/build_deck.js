// Builds architecture/Conduit-CD-architecture.pptx  (node architecture/build_deck.js)
// Structured deck: theme + layouts + placeholders + sections, speaker notes on every slide.
const path = require('path');
const pptxgen = require('pptxgenjs');
const React = require('react');
const ReactDOMServer = require('react-dom/server');
const sharp = require('sharp');
const fa = require('react-icons/fa');

const SKILL = process.env.PPTX_SKILL_DIR;
if (!SKILL) {
  console.error('Set PPTX_SKILL_DIR to the directory holding scripts/apply_theme.js (the pptx skill).');
  process.exit(1);
}
const { applyTheme } = require(path.join(SKILL, 'scripts', 'apply_theme.js'));

const OUT = path.join(__dirname, 'Conduit-CD-architecture.pptx');
const IMG = (n) => path.join(__dirname, n);

// ---------------------------------------------------------------- theme
// Colours mirror the tier colours of the architecture diagram, so the deck and the diagram
// speak one visual language: purple edge, orange application, blue data, green observability,
// red security, slate delivery.
const THEME = {
  name: 'Conduit CD',
  headFontFace: 'Calibri',
  bodyFontFace: 'Calibri',
  colors: {
    dk1: '0F1B2D', lt1: 'FFFFFF', dk2: '1D3557', lt2: 'EEF2F6',
    accent1: '0E7C86', accent2: 'E65100', accent3: '5E35B1',
    accent4: '1565C0', accent5: '2E7D32', accent6: 'C62828',
    hlink: '1565C0', folHlink: '5E35B1',
  },
};

const pres = new pptxgen();
pres.layout = 'LAYOUT_WIDE'; // 13.333 x 7.5 in
pres.theme = { headFontFace: THEME.headFontFace, bodyFontFace: THEME.bodyFontFace };
pres.title = 'Conduit: scalable, secure continuous delivery on AWS';
pres.author = 'Delivery architecture walkthrough';
const C = pres.SchemeColor;
const W = 13.333;
const M = 0.6; // outer margin

// ---------------------------------------------------------------- layouts
pres.defineSlideMaster({
  title: 'TITLE',
  background: { color: C.text2 },
  objects: [
    { placeholder: { options: { name: 'title', type: 'title', x: 0.9, y: 2.2, w: 11.5, h: 1.9, fontSize: 48, bold: true, color: C.background1, align: 'left', valign: 'bottom', margin: 0 }, text: '' } },
    { placeholder: { options: { name: 'body', type: 'body', x: 0.9, y: 4.3, w: 11.0, h: 1.0, fontSize: 22, color: C.background2, align: 'left', valign: 'top', margin: 0 }, text: '' } },
  ],
});

pres.defineSlideMaster({
  title: 'CONTENT',
  background: { color: C.background1 },
  objects: [
    { placeholder: { options: { name: 'title', type: 'title', x: M, y: 0.4, w: W - 2 * M, h: 0.85, fontSize: 36, bold: true, color: C.text1, align: 'left', valign: 'middle', margin: 0 }, text: '' } },
    { text: { text: 'Conduit: scalable, secure continuous delivery on AWS', options: { x: M, y: 7.02, w: 7, h: 0.3, fontSize: 10, color: C.text2, margin: 0 } } },
  ],
  slideNumber: { x: W - M - 0.6, y: 7.02, w: 0.6, h: 0.3, fontSize: 10, color: C.text2, align: 'right' },
});

pres.defineSlideMaster({
  title: 'FULL',
  background: { color: C.background1 },
  objects: [],
  slideNumber: { x: W - M - 0.6, y: 7.1, w: 0.6, h: 0.3, fontSize: 10, color: C.text2, align: 'right' },
});

// ---------------------------------------------------------------- helpers
async function iconPng(Icon, color = '#FFFFFF', size = 256) {
  const svg = ReactDOMServer.renderToStaticMarkup(React.createElement(Icon, { color, size: String(size) }));
  const buf = await sharp(Buffer.from(svg)).png().toBuffer();
  return 'image/png;base64,' + buf.toString('base64');
}

const shadow = () => ({ type: 'outer', color: '000000', opacity: 0.12, blur: 8, offset: 2, angle: 90 });

function card(slide, name, x, y, w, h, fill = C.background2, withShadow = false) {
  const opts = { x, y, w, h, fill: { color: fill }, line: { color: fill, width: 0 }, rectRadius: 0.12, objectName: name };
  if (withShadow) opts.shadow = shadow();
  slide.addShape(pres.ShapeType.roundRect, opts);
}

async function tile(slide, name, Icon, x, y, d, fill) {
  slide.addShape(pres.ShapeType.ellipse, { x, y, w: d, h: d, fill: { color: fill }, line: { color: fill, width: 0 }, objectName: `${name} tile` });
  const p = d * 0.52;
  slide.addImage({ data: await iconPng(Icon), x: x + (d - p) / 2, y: y + (d - p) / 2, w: p, h: p, altText: name, objectName: `${name} icon` });
}

function text(slide, name, t, o) {
  slide.addText(t, { isTextBox: true, margin: 0, objectName: name, valign: 'top', fontSize: 14, color: C.text1, ...o });
}

const bullets = (items, o = {}) =>
  items.map((t, i) => ({ text: t, options: { bullet: { indent: 14 }, breakLine: i < items.length - 1, paraSpaceAfter: 5, ...o } }));

const mono = 'Courier New';

// ================================================================= build
(async () => {
  // ---------------------------------------------------------------- 1 title
  pres.addSection({ title: 'Overview' });
  let s = pres.addSlide({ masterName: 'TITLE', sectionTitle: 'Overview' });
  s.addText('Conduit: scalable, secure continuous delivery on AWS', { placeholder: 'title' });
  s.addText('Architecture walkthrough: infrastructure as code, zero-downtime deploys, performance gates, observability and recovery', { placeholder: 'body' });
  s.addNotes(
    'Opening. The application is the RealWorld "Conduit" blog: an Angular front end, an Express and Prisma API and PostgreSQL. It is deliberately ordinary, because the brief says the application is not scored. ' +
      'What I want to show is the platform around it: how it is provisioned, shipped, observed, protected and recovered. ' +
      'I will go from the picture of the whole system, to how it is built, to how a change reaches production, to how it is operated and protected, and finish with the trade-offs and what I have and have not been able to prove.'
  );

  // ---------------------------------------------------------------- 2 requirements
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Overview' });
  s.addText('Every requirement has a mechanism and a proof', { placeholder: 'title' });
  const reqs = [
    [fa.FaLayerGroup, C.accent3, 'Tiers', 'Edge, application, data and ops tiers, each in its own network layer'],
    [fa.FaCubes, C.accent4, 'Provisioned as code', 'Terraform for infrastructure, Packer and Ansible for the machine image'],
    [fa.FaRocket, C.accent2, 'Automated delivery', 'Build, deploy and test on every merge; approval gate before production'],
    [fa.FaTachometerAlt, C.accent5, 'Performance regressions', 'k6 load test compared with a rolling baseline, proven by a self-test'],
    [fa.FaDatabase, C.accent4, 'Backups at least daily', 'PITR, daily AWS Backup, daily pg_dump, weekly automated restore'],
    [fa.FaStream, C.accent5, 'Logs for every tier', 'CloudWatch Logs, not on hosts; one command to tail any tier'],
    [fa.FaCloud, C.accent1, 'One major cloud', 'AWS, one region chosen by a single variable (eu-north-1 here); optional second region for backup copies'],
    [fa.FaChartLine, C.accent5, 'Historical metrics', 'Per-route latency, RDS, edge and deploy history; dashboard and alarms'],
  ];
  const cw = (W - 2 * M - 0.3) / 2;
  for (let i = 0; i < reqs.length; i++) {
    const [Icon, col, head, desc] = reqs[i];
    const x = M + (i % 2) * (cw + 0.3);
    const y = 1.5 + Math.floor(i / 2) * 1.35;
    card(s, `req card ${i + 1}`, x, y, cw, 1.15);
    await tile(s, head, Icon, x + 0.2, y + 0.2, 0.75, col);
    text(s, `req title ${i + 1}`, head, { x: x + 1.15, y: y + 0.14, w: cw - 1.3, h: 0.35, fontSize: 18, bold: true });
    text(s, `req text ${i + 1}`, desc, { x: x + 1.15, y: y + 0.5, w: cw - 1.3, h: 0.6, fontSize: 14 });
  }
  s.addNotes(
    'The brief lists eight things. This slide is the map from each requirement to what I built. ' +
      'Tiers: edge, application, data, plus an operations node. Provisioning: everything is Terraform, with Packer and Ansible baking the machine image. Delivery: a GitHub Actions pipeline that builds once, tests in staging and promotes to production behind an approval. ' +
      'The bonus item, performance regressions, is a k6 load test whose results are compared with a rolling median of previous runs; I have a self-test that proves the gate catches a slowdown. ' +
      'Backups are layered and, importantly, a restore is tested automatically every week. Logs for every tier go to CloudWatch, and metrics keep their history so bottlenecks can be found after the fact.'
  );

  // ---------------------------------------------------------------- 3 full diagram
  s = pres.addSlide({ masterName: 'FULL', sectionTitle: 'Overview' });
  const dh = 7.0;
  const dw = dh * (1700 / 1010);
  s.addImage({ path: IMG('architecture.png'), x: (W - dw) / 2, y: 0.12, w: dw, h: dh, altText: 'Runtime architecture: edge, application and data tiers inside one VPC across three Availability Zones, with regional services, backups and the delivery plane', objectName: 'architecture diagram' });
  s.addNotes(
    'This is the whole system on one page; the next slides zoom in. ' +
      'Left to right: users reach CloudFront with the WAF attached. Static files come from a private S3 bucket; API calls are forwarded to the load balancer, which only accepts traffic from CloudFront and only with a secret header. ' +
      'Inside the VPC there are three tiers: a public layer with the load balancer and NAT, a private application layer with an Auto Scaling group of identical nodes plus one operations node, and an isolated data layer with PostgreSQL Multi-AZ that has no route to the internet at all. ' +
      'On the right are the regional services: CloudWatch for logs and metrics, Secrets Manager and KMS, Systems Manager instead of SSH, and the backup layers, which can also be copied to a second region. This account is limited to eu-north-1, so the copies are switched off and every backup stays in that region. Bottom left is the delivery plane that I will cover next. ' +
      'The full-resolution PNG and SVG are in the repository if anyone wants to zoom in.'
  );

  // ---------------------------------------------------------------- 4 tiers
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Overview' });
  s.addText('Three tiers and one operations node', { placeholder: 'title' });
  const tiers = [
    [fa.FaGlobe, C.accent3, 'Edge', 'CloudFront + WAF', ['TLS 1.2+, HTTP/3, security headers', '100 requests / 5 min limit on login', 'SPA from a private S3 bucket'], 'API down? The static site still loads.'],
    [fa.FaServer, C.accent2, 'Application', 'ALB + Auto Scaling', ['Immutable image, Node 22 + Express', 'Private subnets, 3 AZs, no SSH', '3 to 12 nodes on CPU and load'], 'Bad node: replaced automatically.'],
    [fa.FaDatabase, C.accent4, 'Data', 'PostgreSQL 16', ['Multi-AZ, synchronous standby', 'Isolated subnets, no internet', 'KMS, TLS, least-privilege role'], 'AZ lost: failover in 1 to 2 minutes, no data loss.'],
    [fa.FaTools, C.text2, 'Operations', 'ASG of one', ['Migrations through SSM', 'Daily pg_dump to S3', 'Weekly restore proof'], 'Node lost: self-heals, users unaffected.'],
  ];
  const tw = (W - 2 * M - 3 * 0.25) / 4;
  for (let i = 0; i < tiers.length; i++) {
    const [Icon, col, name, sub, items, fail] = tiers[i];
    const x = M + i * (tw + 0.25);
    card(s, `tier card ${name}`, x, 1.5, tw, 5.2, C.background2);
    await tile(s, name, Icon, x + 0.25, 1.75, 0.8, col);
    text(s, `tier name ${name}`, name, { x: x + 1.2, y: 1.8, w: tw - 1.35, h: 0.4, fontSize: 22, bold: true });
    text(s, `tier sub ${name}`, sub, { x: x + 1.2, y: 2.2, w: tw - 1.35, h: 0.35, fontSize: 14 });
    text(s, `tier items ${name}`, bullets(items, { fontSize: 16 }), { x: x + 0.25, y: 2.85, w: tw - 0.5, h: 2.4 });
    card(s, `tier failure ${name}`, x + 0.15, 5.4, tw - 0.3, 1.1, C.background1);
    text(s, `tier failure text ${name}`, fail, { x: x + 0.3, y: 5.5, w: tw - 0.6, h: 0.9, fontSize: 14, bold: true, valign: 'middle' });
  }
  s.addNotes(
    'Four layers, each with its own failure behaviour, which is the part I care most about. ' +
      'Edge: CloudFront and the WAF are the only public entry point; even if the API tier is down, the single page app is still served from S3. ' +
      'Application: identical nodes built from one machine image, in private subnets across three zones, with no SSH. A failed node is replaced automatically, and losing a whole zone leaves two thirds of the capacity serving. ' +
      'Data: PostgreSQL with a synchronous standby in another zone; a failover takes a minute or two and loses no data. The subnets have no route to the internet. ' +
      'The operations node runs migrations, backups and the weekly restore test. It sits in an Auto Scaling group of one so it heals itself, and nothing a user does depends on it.'
  );

  // ---------------------------------------------------------------- 5 everything is code
  pres.addSection({ title: 'Build and deliver' });
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Build and deliver' });
  s.addText('Everything is code, in four layers', { placeholder: 'title' });
  const layers = [
    [fa.FaKey, C.text2, 'Bootstrap, once per account', 'State and artifact buckets, GitHub OIDC trust, four pipeline roles', 'infra/terraform/bootstrap'],
    [fa.FaProjectDiagram, C.accent4, 'Environments', 'Staging and production: the same eight modules, different variables', 'infra/terraform/envs, modules'],
    [fa.FaCompactDisc, C.accent2, 'Machine image', 'One image per commit: hardening, Node, CloudWatch agent and the release', 'infra/packer, infra/ansible'],
    [fa.FaPowerOff, C.accent5, 'Boot', 'Role from user data, secrets fetched at boot, healthy only after a readiness check', 'conduit-bootstrap'],
  ];
  for (let i = 0; i < layers.length; i++) {
    const [Icon, col, head, desc, where] = layers[i];
    const y = 1.5 + i * 1.3;
    card(s, `layer card ${i + 1}`, M, y, W - 2 * M, 1.1);
    await tile(s, head, Icon, M + 0.25, y + 0.17, 0.76, col);
    text(s, `layer title ${i + 1}`, head, { x: M + 1.3, y: y + 0.14, w: 6.2, h: 0.4, fontSize: 20, bold: true });
    text(s, `layer text ${i + 1}`, desc, { x: M + 1.3, y: y + 0.55, w: 7.4, h: 0.5, fontSize: 14 });
    text(s, `layer path ${i + 1}`, where, { x: 9.2, y: y + 0.3, w: 3.3, h: 0.5, fontSize: 13, fontFace: mono, color: C.text2, valign: 'middle', align: 'right' });
  }
  s.addNotes(
    'Four layers, so nobody ever clicks in a console. ' +
      'Bootstrap runs once per AWS account and creates the state bucket, the artifact bucket and the trust relationship with GitHub, so the pipeline never holds long-lived keys. ' +
      'Staging and production are the same eight Terraform modules with different variables: staging is smaller and can be stopped overnight, production has Multi-AZ, a NAT per zone and deletion protection. ' +
      'Packer and Ansible bake one machine image per commit: operating system hardening, Node, the CloudWatch agent and the release itself. ' +
      'At boot a small script reads the role from user data, fetches secrets from Secrets Manager, starts the service and only then lets the node count as healthy, by calling a readiness endpoint that touches the database.'
  );

  // ---------------------------------------------------------------- 6 pipeline
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Build and deliver' });
  s.addText('Build once, promote the same artifact', { placeholder: 'title' });
  const stages = [
    ['Pull request', C.text2, ['Lint, unit tests, bundle budgets', 'Release tarball against real Postgres + Hurl', 'Migration and IaC checks', 'Terraform plan as a comment']],
    ['Build (main)', C.accent2, ['Package once: API, SPA, migrations', 'SBOM for every release', 'Packer + Ansible bake one image per commit']],
    ['Staging', C.accent4, ['Migrate, rolling deploy', 'Smoke, Hurl API, Playwright', 'k6 load test and regression gate']],
    ['Production', C.accent6, ['Manual approval', 'RDS snapshot, expand-only migration', 'Rolling deploy, auto-rollback', 'Smoke test, then frontend']],
  ];
  const sw = (W - 2 * M - 3 * 0.4) / 4;
  for (let i = 0; i < stages.length; i++) {
    const [name, col, items] = stages[i];
    const x = M + i * (sw + 0.4);
    card(s, `stage card ${name}`, x, 1.5, sw, 4.35, C.background2);
    s.addShape(pres.ShapeType.roundRect, { x: x + 0.2, y: 1.7, w: sw - 0.4, h: 0.6, fill: { color: col }, line: { color: col, width: 0 }, rectRadius: 0.1, objectName: `stage header ${name}` });
    text(s, `stage header text ${name}`, name, { x: x + 0.2, y: 1.7, w: sw - 0.4, h: 0.6, fontSize: 18, bold: true, color: C.background1, align: 'center', valign: 'middle' });
    text(s, `stage items ${name}`, bullets(items, { fontSize: 16, paraSpaceAfter: 8 }), { x: x + 0.25, y: 2.55, w: sw - 0.5, h: 3.2 });
    if (i < stages.length - 1) {
      s.addShape(pres.ShapeType.rightArrow, { x: x + sw + 0.06, y: 3.45, w: 0.28, h: 0.4, fill: { color: C.text2 }, line: { color: C.text2, width: 0 }, objectName: `stage arrow ${i + 1}` });
    }
  }
  card(s, 'pipeline banner', M, 6.05, W - 2 * M, 0.75, C.text2);
  text(s, 'pipeline banner text', 'If any stage fails, production keeps serving the previous release.', { x: M + 0.3, y: 6.05, w: W - 2 * M - 0.6, h: 0.75, fontSize: 18, bold: true, color: C.background1, valign: 'middle', align: 'center' });
  s.addNotes(
    'The principle is: build once, test the artifact, promote the same bytes. ' +
      'On a pull request, nothing needs AWS credentials except a read-only Terraform plan. The interesting job is the one that takes the real release tarball, starts it in production mode against a Postgres container as the least-privilege database role, and runs the RealWorld Hurl API suite against it. ' +
      'On merge to main, the artifacts are built exactly once and a machine image is baked, with an SBOM. Staging then runs migrate, rolling deploy, smoke test, the API suite, browser tests and the load test with the regression gate. ' +
      'Production is the same sequence behind a manual approval, with an RDS snapshot first. All of AWS access is via short-lived OIDC credentials, with a separate narrowly scoped role per stage. ' +
      'One script, deploy.sh, performs the rollout for both environments, so what I test in staging is the code path production uses.'
  );

  // ---------------------------------------------------------------- 7 rollout
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Build and deliver' });
  s.addText('Zero-downtime rollout, automatic rollback', { placeholder: 'title' });
  const steps = [
    'Resolve the image for the commit; remember the running release',
    'Snapshot the database (production)',
    'Migrate through SSM on the ops node',
    'Apply: new launch template, instance refresh',
    'Smoke test: 40 samples, every one from the new release',
    'On failure: re-apply the previous image and re-test it',
  ];
  for (let i = 0; i < steps.length; i++) {
    const y = 1.55 + i * 0.84;
    s.addShape(pres.ShapeType.ellipse, { x: M, y: y + 0.04, w: 0.5, h: 0.5, fill: { color: C.accent2 }, line: { color: C.accent2, width: 0 }, objectName: `step badge ${i + 1}` });
    text(s, `step number ${i + 1}`, String(i + 1), { x: M, y: y + 0.04, w: 0.5, h: 0.5, fontSize: 16, bold: true, color: C.background1, align: 'center', valign: 'middle' });
    text(s, `step text ${i + 1}`, steps[i], { x: M + 0.75, y, w: 6.9, h: 0.6, fontSize: 16, valign: 'middle' });
  }
  const stats = [
    ['100%', 'healthy floor: capacity never drops during a deploy', C.accent5],
    ['200%', 'surge allowed: new nodes start before old ones retire', C.accent4],
    ['2', 'guard alarms (5xx rate, p99 latency) trigger rollback mid-rollout', C.accent6],
  ];
  for (let i = 0; i < stats.length; i++) {
    const [big, label, col] = stats[i];
    const y = 1.5 + i * 1.75;
    card(s, `stat card ${i + 1}`, 8.6, y, W - M - 8.6, 1.55, C.background2);
    text(s, `stat value ${i + 1}`, big, { x: 8.85, y: y + 0.15, w: 1.9, h: 1.25, fontSize: 48, bold: true, color: col, valign: 'middle' });
    text(s, `stat label ${i + 1}`, label, { x: 10.7, y: y + 0.15, w: W - M - 10.9, h: 1.25, fontSize: 14, valign: 'middle' });
  }
  s.addNotes(
    'The rollout is replace-then-retire, using an Auto Scaling instance refresh. The healthy floor is 100 percent and the group may surge to 200, so a new node must pass the boot-time readiness gate and the load balancer health check before an old one is retired. ' +
      'Two CloudWatch alarms, 5xx rate and p99 latency, are attached to the refresh as rollback triggers, so a bad release is reversed while it is rolling out, before it is everywhere. ' +
      'Afterwards the smoke test samples forty responses and requires every one to carry the new release in a version header, which proves the rollout really completed. If anything fails, deploy.sh re-applies the previous image, which is recorded in SSM Parameter Store, and tests it again. ' +
      'Exit code three, rollback also failed, is the only state that needs a human immediately.'
  );

  // ---------------------------------------------------------------- 8 migrations
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Build and deliver' });
  s.addText('Database changes: expand first, contract later', { placeholder: 'title' });
  const colw = (W - 2 * M - 1.0) / 2;
  card(s, 'release n card', M, 1.5, colw, 2.2, C.background2);
  text(s, 'release n title', 'Release N: expand', { x: M + 0.3, y: 1.65, w: colw - 0.6, h: 0.4, fontSize: 20, bold: true, color: C.accent5 });
  text(s, 'release n text', bullets(['Add tables, columns, indexes', 'Old and new code both run on this schema', 'Safe to roll back at any moment'], { fontSize: 16 }), { x: M + 0.3, y: 2.2, w: colw - 0.6, h: 1.4 });
  s.addShape(pres.ShapeType.rightArrow, { x: M + colw + 0.2, y: 2.35, w: 0.6, h: 0.6, fill: { color: C.text2 }, line: { color: C.text2, width: 0 }, objectName: 'expand to contract arrow' });
  card(s, 'release n1 card', M + colw + 1.0, 1.5, colw, 2.2, C.background2);
  text(s, 'release n1 title', 'Release N+1: contract', { x: M + colw + 1.3, y: 1.65, w: colw - 0.6, h: 0.4, fontSize: 20, bold: true, color: C.accent6 });
  text(s, 'release n1 text', bullets(['Drop or rename what nothing uses', 'Needs [destructive-migration-ok] in the commit', 'Only after N is fully rolled out'], { fontSize: 16 }), { x: M + colw + 1.3, y: 2.2, w: colw - 0.6, h: 1.4 });
  const tbl = [
    [
      { text: 'During a rollout', options: { bold: true, color: C.background1, fill: { color: C.text2 } } },
      { text: 'Schema before migration', options: { bold: true, color: C.background1, fill: { color: C.text2 }, align: 'center' } },
      { text: 'Schema after expand', options: { bold: true, color: C.background1, fill: { color: C.text2 }, align: 'center' } },
    ],
    [{ text: 'Old code', options: { bold: true } }, { text: 'works', options: { align: 'center', color: C.accent5 } }, { text: 'works', options: { align: 'center', color: C.accent5 } }],
    [{ text: 'New code', options: { bold: true } }, { text: 'never runs: migration goes first', options: { align: 'center' } }, { text: 'works', options: { align: 'center', color: C.accent5 } }],
  ];
  s.addTable(tbl, { x: M, y: 4.1, w: 8.2, colW: [2.2, 3.2, 2.8], rowH: 0.5, fontSize: 14, color: C.text1, border: { type: 'solid', pt: 0.75, color: 'C9D1DA' }, valign: 'middle', objectName: 'compatibility table' });
  card(s, 'migration guard card', 9.2, 4.1, W - M - 9.2, 1.5, C.text2);
  text(s, 'migration guard text', 'CI fails any new migration with DROP, RENAME or SET NOT NULL', { x: 9.4, y: 4.2, w: W - M - 9.6, h: 1.3, fontSize: 14, bold: true, color: C.background1, valign: 'middle' });
  text(s, 'migration caption', 'This is also why a rollback never needs a database rollback: the old code runs on the new schema.', { x: M, y: 5.95, w: W - 2 * M, h: 0.5, fontSize: 16, bold: true, color: C.text1 });
  s.addNotes(
    'A rolling deploy means two versions of the code run side by side against one schema for a while. So migrations must be backward compatible. ' +
      'The pattern is expand then contract: release N only adds, release N plus one removes what nothing uses any more. ' +
      'CI enforces it: a script scans new migrations and fails on drop, rename or set not null unless the commit explicitly says it is a deliberate destructive change. ' +
      'The payoff is that rolling back never requires rolling back the database, which is the hard and dangerous part of most rollbacks. For genuine data damage there is point-in-time recovery, which I will show in the backup section.'
  );

  // ---------------------------------------------------------------- 9 perf gate
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Build and deliver' });
  s.addText('Catching performance regressions in the pipeline', { placeholder: 'title' });
  const cats = ['list_articles', 'list_by_tag', 'get_article', 'get_comments', 'tags', 'get_profile'];
  s.addChart(pres.charts.BAR, [
    { name: 'Baseline (median of past runs)', labels: cats, values: [5.9, 5.9, 5.8, 5.8, 5.8, 5.7] },
    { name: 'Run with +80 ms on /api/articles', labels: cats, values: [98.0, 98.1, 98.5, 97.0, 5.9, 5.8] },
  ], {
    x: M, y: 1.45, w: 7.4, h: 5.2, barDir: 'col', barGrouping: 'clustered', barGapWidthPct: 60,
    chartColors: [THEME.colors.accent4, THEME.colors.accent6],
    showTitle: true, title: 'p95 latency per endpoint (ms), gate self-test', titleFontSize: 14, titleColor: THEME.colors.dk1, titleFontFace: '+mn-lt',
    showValue: true, dataLabelFontSize: 11, dataLabelColor: THEME.colors.dk1, dataLabelFontFace: '+mn-lt', dataLabelPosition: 'outEnd', dataLabelFormatCode: '0.0',
    catAxisLabelColor: THEME.colors.dk1, catAxisLabelFontSize: 11, catAxisLabelFontFace: '+mn-lt',
    valAxisLabelColor: THEME.colors.dk1, valAxisLabelFontSize: 11, valAxisLabelFontFace: '+mn-lt',
    valGridLine: { color: 'DDE3EA', size: 0.75 }, catGridLine: { style: 'none' },
    showLegend: true, legendPos: 'b', legendFontSize: 12, legendColor: THEME.colors.dk1, legendFontFace: '+mn-lt',
    objectName: 'regression gate chart',
  });
  const rules = [
    [fa.FaBalanceScale, C.accent4, 'Relative gate', 'Fail when p95 is over +20% and +25 ms versus the median of the last 10 runs'],
    [fa.FaBan, C.accent6, 'Clean baseline', 'A regressed run is never added to the baseline'],
    [fa.FaBullseye, C.accent5, 'Absolute SLOs', 'p95 under 500 ms, error rate under 1%, in the same k6 script'],
  ];
  for (let i = 0; i < rules.length; i++) {
    const [Icon, col, head, desc] = rules[i];
    const y = 1.5 + i * 1.75;
    card(s, `rule card ${i + 1}`, 8.3, y, W - M - 8.3, 1.55, C.background2);
    await tile(s, head, Icon, 8.5, y + 0.4, 0.75, col);
    text(s, `rule title ${i + 1}`, head, { x: 9.45, y: y + 0.12, w: W - M - 9.6, h: 0.35, fontSize: 16, bold: true });
    text(s, `rule text ${i + 1}`, desc, { x: 9.45, y: y + 0.5, w: W - M - 9.6, h: 1.0, fontSize: 14 });
  }
  s.addNotes(
    'This is the bonus requirement. A fixed threshold only trips when things are already bad, and comparing with the previous run alone is noisy. So the gate compares each endpoint with the median of the previous ten runs of that environment, stored in S3. ' +
      'An endpoint regresses only if it is both more than twenty percent and more than twenty-five milliseconds slower, so tiny changes on fast endpoints do not flap the pipeline. The load is an open model, constant arrival rate, so a slow server shows up as latency rather than silently throttling the test. ' +
      'The chart is real output from the self-test: it runs the actual k6 script and comparator against a mock API. Healthy runs pass; with eighty milliseconds added to the articles routes the gate fails and names list articles, get article, get comments and list by tag, while tags and profile stay green. ' +
      'The regressed run is not added to the baseline, so a regression can never become the new normal. In production use it runs against staging after every deploy, and the results are published as CloudWatch metrics. Absolute SLOs are enforced by the same script as a floor. ' +
      'Caveat: the chart is from the mock API self-test, not from a real AWS environment.'
  );

  // ---------------------------------------------------------------- 10 observability
  pres.addSection({ title: 'Operate and protect' });
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Operate and protect' });
  s.addText('Logs for every tier, metrics with history', { placeholder: 'title' });
  const hdr = (t) => ({ text: t, options: { bold: true, color: C.background1, fill: { color: C.accent5 } } });
  const logRows = [
    [hdr('Tier'), hdr('What is logged'), hdr('Where')],
    ['Application', 'JSON access, runtime, slow SQL', 'CloudWatch /app'],
    ['Host', 'OS, audit, cloud-init', 'CloudWatch /system'],
    ['Operations', 'Migrations, backups, restore proof', 'CloudWatch /ops'],
    ['Database', 'PostgreSQL and upgrade logs', 'CloudWatch (RDS groups)'],
    ['Edge', 'CloudFront and WAF decisions', 'CloudWatch'],
    ['Network', 'ALB access, VPC flow', 'S3, CloudWatch'],
  ];
  s.addTable(logRows, { x: M, y: 1.5, w: 7.7, colW: [1.6, 3.4, 2.7], rowH: 0.62, fontSize: 14, color: C.text1, border: { type: 'solid', pt: 0.75, color: 'C9D1DA' }, valign: 'middle', objectName: 'log sources table' });
  const obs = [
    ['p50 / p95 / p99', 'latency per route, from the JSON access log', C.accent5],
    ['18', 'alarms, including anomaly detection on p95 latency', C.accent6],
    ['15 months', 'of metric history for trends and capacity', C.accent4],
  ];
  for (let i = 0; i < obs.length; i++) {
    const [big, label, col] = obs[i];
    const y = 1.5 + i * 1.45;
    card(s, `obs card ${i + 1}`, 8.7, y, W - M - 8.7, 1.3, C.background2);
    text(s, `obs value ${i + 1}`, big, { x: 8.9, y: y + 0.1, w: W - M - 9.1, h: 0.6, fontSize: 28, bold: true, color: col, valign: 'middle' });
    text(s, `obs label ${i + 1}`, label, { x: 8.9, y: y + 0.7, w: W - M - 9.1, h: 0.5, fontSize: 14 });
  }
  card(s, 'obs tail card', M, 6.0, 7.7, 0.65, C.text2);
  text(s, 'obs tail command', 'logs.sh production app --errors --since 30m --follow', { x: M + 0.25, y: 6.0, w: 7.2, h: 0.65, fontSize: 14, fontFace: mono, color: C.background1, valign: 'middle' });
  s.addNotes(
    'The brief says logs must be easily accessible and not just on hosts. Every tier ships to CloudWatch: the application writes one JSON line per request, the agent ships OS and audit logs, the ops node logs its jobs, and the database, CloudFront, WAF and flow logs are exported. ALB access logs go to S3. ' +
      'Any of them can be tailed from a terminal with one script, or queried in Logs Insights with the saved queries Terraform creates, for example the slowest routes, 5xx errors, or tracing a request id. ' +
      'For history: metric filters turn the JSON access log into per-route latency percentiles and error counts, so a bottleneck can be located after the fact. Add host, RDS with Performance Insights, edge, deploy and load-test metrics, one dashboard per environment, and eighteen alarms including anomaly detection on p95 latency. ' +
      'An independent synthetic probe from GitHub also checks the public URL every fifteen minutes, so an outage of monitoring itself is still noticed.'
  );

  // ---------------------------------------------------------------- 11 backups
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Operate and protect' });
  s.addText('Backups you have actually restored', { placeholder: 'title' });
  const bh = (t) => ({ text: t, options: { bold: true, color: C.background1, fill: { color: C.accent4 } } });
  s.addTable(
    [
      [bh('Layer'), bh('Frequency'), bh('Kept')],
      ['RDS point-in-time', 'continuous', '35 days'],
      ['AWS Backup (+ optional DR copy)', 'daily, monthly', '35 days, 1 year'],
      ['pg_dump to versioned S3 (replicated)', 'daily', 'lifecycle rule'],
      [{ text: 'Restore into a scratch DB', options: { bold: true, color: C.accent5 } }, { text: 'weekly', options: { bold: true, color: C.accent5 } }, { text: 'alarm if it stops', options: { bold: true, color: C.accent5 } }],
    ],
    { x: M, y: 1.5, w: 6.6, colW: [3.3, 1.5, 1.8], rowH: 0.7, fontSize: 14, color: C.text1, border: { type: 'solid', pt: 0.75, color: 'C9D1DA' }, valign: 'middle', objectName: 'backup layers table' }
  );
  const rh = (t) => ({ text: t, options: { bold: true, color: C.background1, fill: { color: C.text2 } } });
  s.addTable(
    [
      [rh('Scenario'), rh('RPO'), rh('RTO')],
      ['Node lost', '0', '~3 min'],
      ['AZ lost', '0', '1 to 2 min'],
      ['Bad release', '0', 'minutes'],
      ['Bad data / migration', 'seconds', '~30 min'],
      ['Region lost', 'up to 24 h', 'hours'],
    ],
    { x: 7.5, y: 1.5, w: W - M - 7.5, colW: [2.4, 1.2, 1.63], rowH: 0.58, fontSize: 14, color: C.text1, border: { type: 'solid', pt: 0.75, color: 'C9D1DA' }, valign: 'middle', objectName: 'rpo rto table' }
  );
  card(s, 'restore proof callout', M, 5.3, 6.6, 1.35, C.background2);
  text(s, 'restore proof text', 'A backup that has never been restored is a hope. Every week the newest dump is restored, sanity-checked and dropped; a missing proof raises an alarm.', { x: M + 0.25, y: 5.35, w: 6.1, h: 1.25, fontSize: 14, bold: true, valign: 'middle' });
  card(s, 'dr caveat card', 7.5, 5.3, W - M - 7.5, 1.35, C.background2);
  text(s, 'dr caveat', 'Region loss: the rebuild is documented but not yet rehearsed (see runbook).', { x: 7.75, y: 5.35, w: W - M - 8.0, h: 1.25, fontSize: 14, color: C.accent6, bold: true, valign: 'middle' });
  s.addNotes(
    'Backups are layered because they fail for different reasons. RDS point-in-time recovery for bad migrations and accidental deletes, to any second in 35 days. AWS Backup for an independent, vault-locked copy that can also be copied to a second region. A daily logical dump to a versioned, KMS-encrypted S3 bucket, optionally replicated cross-region, which is portable across PostgreSQL versions. The demo account only allows eu-north-1, so cross-region copies are off there; that is one variable, enable_dr_copy, on a normal account. ' +
      'Nothing else is mutable: the machine images, release artifacts and the single page app are all rebuilt from git. ' +
      'The part I would stress is the weekly restore proof: the latest dump is restored into a scratch database on the live instance, checked, and dropped. The metric and alarms treat missing data as failure, so if the job silently stops you still hear about it. ' +
      'The table on the right is the recovery objectives per scenario. Be upfront: the region-loss rebuild is a documented manual procedure with known gaps, such as copying the machine image into the DR region, and I have not rehearsed it.'
  );

  // ---------------------------------------------------------------- 12 security
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Operate and protect' });
  s.addText('Security in layers', { placeholder: 'title' });
  const sec = [
    [fa.FaIdBadge, C.accent6, 'Identity', 'GitHub OIDC: no stored keys; one role per stage, scoped to one environment'],
    [fa.FaNetworkWired, C.accent3, 'Network', 'One public entry; origin lock-down; security groups reference each other'],
    [fa.FaServer, C.accent2, 'Hosts', 'Immutable, no SSH, IMDSv2, sandboxed service, audit rules'],
    [fa.FaLock, C.accent4, 'Data', 'KMS at rest, TLS in transit, deletion protection, vault lock'],
    [fa.FaKey, C.accent6, 'Secrets', 'Secrets Manager; API refuses to start without a JWT secret'],
    [fa.FaBoxOpen, C.accent5, 'Supply chain', 'SBOM per release, npm audit, Dependabot, CodeQL'],
  ];
  const gw = (W - 2 * M - 2 * 0.3) / 3;
  for (let i = 0; i < sec.length; i++) {
    const [Icon, col, head, desc] = sec[i];
    const x = M + (i % 3) * (gw + 0.3);
    const y = 1.5 + Math.floor(i / 3) * 2.65;
    card(s, `sec card ${head}`, x, y, gw, 2.4, C.background2);
    await tile(s, head, Icon, x + 0.25, y + 0.25, 0.75, col);
    text(s, `sec title ${head}`, head, { x: x + 1.15, y: y + 0.38, w: gw - 1.3, h: 0.5, fontSize: 20, bold: true, valign: 'middle' });
    text(s, `sec text ${head}`, desc, { x: x + 0.25, y: y + 1.2, w: gw - 0.5, h: 1.1, fontSize: 16 });
  }
  s.addNotes(
    'Security by layer. Identity: the pipeline holds no AWS keys. GitHub proves its identity with OIDC and assumes one of four roles, plan, build, staging or production; the trust policy pins the repository and the branch or environment, so only a job that passed the production approval can touch production, and each deploy policy denies the other environment. ' +
      'Network: CloudFront is the only public entry; the load balancer only accepts CloudFront and a secret header; each tier references the previous tier is security group rather than a CIDR range; the database subnets have no internet route. ' +
      'Hosts are immutable with no SSH; the service runs sandboxed under systemd. Data is encrypted with a per-environment KMS key at rest and TLS in transit. Secrets live in Secrets Manager and are fetched at boot; the API will not start in production without a JWT secret, which fixes a hard-coded fallback in the upstream app. ' +
      'Supply chain: an SBOM per release, dependency audit in CI, Dependabot for actions, npm, pip and Terraform providers.'
  );

  // ---------------------------------------------------------------- 13 operate
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Operate and protect' });
  s.addText('Runtime control: scale, stop, start, roll back', { placeholder: 'title' });
  const scaleStats = [
    ['3 to 12', 'application nodes in production', C.accent2],
    ['50%', 'CPU target tracking', C.accent4],
    ['3000/min', 'requests per node target', C.accent5],
  ];
  for (let i = 0; i < scaleStats.length; i++) {
    const [big, label, col] = scaleStats[i];
    const y = 1.5 + i * 1.75;
    card(s, `scale card ${i + 1}`, M, y, 4.1, 1.55, C.background2);
    text(s, `scale value ${i + 1}`, big, { x: M + 0.25, y: y + 0.1, w: 3.6, h: 0.9, fontSize: 40, bold: true, color: col, valign: 'middle' });
    text(s, `scale label ${i + 1}`, label, { x: M + 0.25, y: y + 0.95, w: 3.6, h: 0.5, fontSize: 14 });
  }
  const ch = (t) => ({ text: t, options: { bold: true, color: C.background1, fill: { color: C.text2 } } });
  const cmd = (t) => ({ text: t, options: { fontFace: mono, fontSize: 13, color: C.text2 } });
  s.addTable(
    [
      [ch('Script'), ch('What it does')],
      [cmd('status.sh <env>'), 'Release, nodes, targets, DB, backups, alarms'],
      [cmd('scale.sh <env> N'), 'Set capacity within min..max'],
      [cmd('stop.sh / start.sh'), 'Save money on staging; capacity restored'],
      [cmd('restart.sh <env>'), 'Rolling replacement without a release'],
      [cmd('rollback.sh <env>'), 'Back to the previous release'],
      [cmd('logs.sh <env> <tier>'), 'Tail or query any log group'],
    ],
    { x: 5.1, y: 1.5, w: W - M - 5.1, colW: [2.9, W - M - 5.1 - 2.9], rowH: 0.66, fontSize: 14, color: C.text1, border: { type: 'solid', pt: 0.75, color: 'C9D1DA' }, valign: 'middle', objectName: 'runtime scripts table' }
  );
  text(s, 'runtime caption', 'Production stop is guarded: it needs an environment flag and an explicit --yes.', { x: 5.1, y: 6.3, w: W - M - 5.1, h: 0.4, fontSize: 14, bold: true, color: C.accent6 });
  s.addNotes(
    'Normal scaling is automatic: target tracking adds nodes at 50 percent CPU or 3000 requests per minute per node, between three and twelve in production. ' +
      'For everything else there are scripts in ops/scripts/runtime. Status gives a one-screen summary. Scale sets capacity manually for planned events. Stop and start put staging to sleep overnight, saving the previous capacity in SSM so it comes back exactly as it was. Restart does a rolling replacement without a new release, for example to pick up a rotated secret. Rollback goes to the previous release. Logs tails or queries any log group. ' +
      'Production stop is deliberately awkward: it requires an environment variable and an explicit flag.'
  );

  // ---------------------------------------------------------------- 14 cost
  pres.addSection({ title: 'Decisions' });
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Decisions' });
  s.addText('Cost: about 1,000 USD a month for production', { placeholder: 'title' });
  const costLabels = ['App nodes (3 x m6i.large)', 'RDS Multi-AZ', 'VPC interface endpoints', 'NAT gateways (3)', 'CloudWatch', 'CloudFront + WAF', 'Backups, S3, KMS, secrets', 'ALB', 'Ops node'];
  const costValues = [235, 280, 170, 105, 70, 40, 30, 25, 15];
  s.addChart(pres.charts.BAR, [{ name: 'USD per month (approx.)', labels: costLabels, values: costValues }], {
    x: M, y: 1.45, w: 7.9, h: 5.3, barDir: 'bar', barGapWidthPct: 45,
    chartColors: [THEME.colors.accent4],
    showTitle: true, title: 'Approximate production cost, USD per month', titleFontSize: 14, titleColor: THEME.colors.dk1, titleFontFace: '+mn-lt',
    showValue: true, dataLabelFontSize: 11, dataLabelColor: THEME.colors.dk1, dataLabelFontFace: '+mn-lt', dataLabelPosition: 'outEnd', dataLabelFormatCode: '0',
    catAxisLabelColor: THEME.colors.dk1, catAxisLabelFontSize: 11, catAxisLabelFontFace: '+mn-lt', catAxisOrientation: 'maxMin',
    valAxisLabelColor: THEME.colors.dk1, valAxisLabelFontSize: 11, valAxisLabelFontFace: '+mn-lt', valAxisHidden: true,
    valGridLine: { style: 'none' }, catGridLine: { style: 'none' }, showLegend: false,
    objectName: 'cost chart',
  });
  card(s, 'cost levers card', 8.8, 1.5, W - M - 8.8, 3.55, C.background2);
  text(s, 'cost levers title', 'Biggest levers', { x: 9.05, y: 1.65, w: W - M - 9.3, h: 0.4, fontSize: 18, bold: true });
  text(s, 'cost levers list', bullets(['Interface endpoints off: about 170 USD less', 'Single NAT gateway', 'Savings Plan on the steady base', 'Stop staging overnight'], { fontSize: 16, paraSpaceAfter: 10 }), { x: 9.05, y: 2.2, w: W - M - 9.3, h: 2.7 });
  card(s, 'cost staging card', 8.8, 5.25, W - M - 8.8, 1.4, C.text2);
  text(s, 'cost staging text', 'Staging: about 150 to 190 USD a month, less when stopped.', { x: 9.05, y: 5.3, w: W - M - 9.3, h: 1.3, fontSize: 16, bold: true, color: C.background1, valign: 'middle' });
  s.addNotes(
    'These are order-of-magnitude list-price estimates for an EU region, prepared for eu-west-1 and similar in eu-north-1, from my memory of AWS pricing, not a quote; check them in the AWS Pricing Calculator. ' +
      'Production lands around nine hundred to a thousand and fifty dollars a month. Compute, the database and the network, meaning NAT gateways and the optional interface endpoints, are about three quarters of it. ' +
      'The interface endpoints are a security versus cost trade-off: they keep management traffic off the internet but cost roughly 170 dollars. It is one variable to turn off. Staging is about a sixth of production and can be stopped overnight.'
  );

  // ---------------------------------------------------------------- 15 decisions
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Decisions' });
  s.addText('Decisions, and what would change them', { placeholder: 'title' });
  const dhd = (t) => ({ text: t, options: { bold: true, color: C.background1, fill: { color: C.text2 } } });
  s.addTable(
    [
      [dhd('Decision'), dhd('Why'), dhd('Switch when')],
      [{ text: 'EC2 + immutable AMIs', options: { bold: true } }, 'One process, fewer moving parts, same rollout semantics', 'Many services: ECS or EKS'],
      [{ text: 'CloudWatch', options: { bold: true } }, 'No extra infrastructure, native alarms and anomaly detection', 'Cost per GB or cross-cloud: Prometheus, Grafana, Loki'],
      [{ text: 'Instance refresh + guard alarms', options: { bold: true } }, 'Capacity-preserving, automatic rollback, cheap', 'Need percentage canaries: weighted target groups'],
      [{ text: 'Expand / contract migrations', options: { bold: true } }, 'Rolling updates and rollbacks stay safe', 'Downtime is acceptable: maintenance window'],
      [{ text: 'Ops node, no bastion', options: { bold: true } }, 'Jobs run next to the DB, reached only via SSM', 'More jobs: ECS tasks or Lambda'],
    ],
    { x: M, y: 1.5, w: W - 2 * M, colW: [3.4, 4.9, W - 2 * M - 8.3], rowH: 0.88, fontSize: 14, color: C.text1, border: { type: 'solid', pt: 0.75, color: 'C9D1DA' }, valign: 'middle', objectName: 'decisions table' }
  );
  s.addNotes(
    'The main decisions and the condition that would make me change each. ' +
      'I chose EC2 with immutable images because the workload is one process; containers would add a registry and a cluster for no gain here, but the rollout semantics are the same and I would move to ECS or EKS with many services. ' +
      'CloudWatch over Prometheus and Grafana to avoid running monitoring infrastructure; the JSON log contract makes a move mechanical. Instance refresh with guard alarms instead of canaries: it preserves capacity and rolls back automatically, but it does not shift traffic by percentage. ' +
      'Expand and contract migrations trade a little discipline for safe rollbacks. The ops node avoids a bastion or giving CI database access. ' +
      'Accepted trade-offs documented in the architecture notes: no IAM permission boundary yet, the pull-request plan role can read Terraform state, actions are pinned by version rather than commit SHA, and both environments share one AWS account.'
  );

  // ---------------------------------------------------------------- 16 verification
  s = pres.addSlide({ masterName: 'CONTENT', sectionTitle: 'Decisions' });
  s.addText('What is proven, and what is next', { placeholder: 'title' });
  const half = (W - 2 * M - 0.4) / 2;
  card(s, 'proven card', M, 1.5, half, 4.5, C.background2);
  await tile(s, 'proven', fa.FaCheck, M + 0.25, 1.7, 0.6, C.accent5);
  text(s, 'proven title', 'Executed here', { x: M + 1.05, y: 1.75, w: half - 1.3, h: 0.5, fontSize: 20, bold: true, valign: 'middle' });
  text(s, 'proven list', bullets([
    'Terraform validate on every root, tflint clean',
    'ansible-lint, shellcheck, actionlint clean',
    'Builds, backend lint, 180 of 180 frontend tests',
    'Performance gate end to end against a mock API',
  ], { fontSize: 18, paraSpaceAfter: 12 }), { x: M + 0.25, y: 2.55, w: half - 0.5, h: 3.3 });
  card(s, 'pending card', M + half + 0.4, 1.5, half, 4.5, C.background2);
  await tile(s, 'pending', fa.FaCloud, M + half + 0.65, 1.7, 0.6, C.accent2);
  text(s, 'pending title', 'Needs a real AWS account', { x: M + half + 1.45, y: 1.75, w: half - 1.7, h: 0.5, fontSize: 20, bold: true, valign: 'middle' });
  text(s, 'pending list', bullets([
    'plan / apply, image bake, a live deploy and rollback',
    'Hurl and Playwright on a running backend (CI job is ready)',
    'Lock files committed after the first init',
    'Region-loss rebuild rehearsal',
  ], { fontSize: 18, paraSpaceAfter: 12 }), { x: M + half + 0.65, y: 2.55, w: half - 0.5, h: 3.3 });
  card(s, 'next card', M, 6.2, W - 2 * M, 0.65, C.text2);
  text(s, 'next text', 'Next: run end to end in an account, turn on DR copies on an unrestricted account, RDS Proxy, canary stage, pin actions by SHA', { x: M + 0.3, y: 6.2, w: W - 2 * M - 0.6, h: 0.65, fontSize: 14, bold: true, color: C.background1, valign: 'middle' });
  s.addNotes(
    'I want to be exact about what has been executed. I did not have an AWS account while building this. Everything that can be checked without one has been: Terraform validates for the bootstrap stack and both environments against the real provider schema, tflint is clean, Ansible lint, shellcheck and the workflow linter are clean, the builds and unit tests pass, and the performance gate was run end to end against a mock API. ' +
      'What has not run: an actual apply, the image bake, a live deployment, rollback or restore, and the Hurl and Playwright suites against a live backend, because the Prisma engine download was blocked in my sandbox. The CI job that exercises the release artifact against Postgres is written to catch that on the first pull request. ' +
      'I expect the first real run to surface a few small issues, mostly IAM details. The scripts are idempotent so fixing and re-running is cheap. The next steps are listed at the bottom.'
  );

  // ---------------------------------------------------------------- 17 close
  s = pres.addSlide({ masterName: 'TITLE', sectionTitle: 'Decisions' });
  s.addText('Questions', { placeholder: 'title' });
  s.addText('Start with README.md, architecture/ARCHITECTURE.md and RUNBOOK.md; the pipeline is in .github/workflows and ops/scripts', { placeholder: 'body' });
  s.addNotes('Close. Suggested walk-through if there is time: the diagram, a pull request run, a deploy with a rollback, a restore from the runbook, and the performance gate self-test.');

  await pres.writeFile({ fileName: OUT });
  await applyTheme(OUT, THEME);
  console.log('written', OUT);
})();

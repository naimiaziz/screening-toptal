# Architecture

![Runtime architecture](architecture.png)

*(source: `build_diagrams.py` generates `architecture.svg` / `.png` and `pipeline.svg` / `.png`)*

The application (RealWorld "Conduit": Angular SPA + Express/Prisma API + PostgreSQL) is
deliberately ordinary. The design effort went into everything around it: how it is provisioned,
shipped, observed, protected and recovered.

## 1. Principles

1. **Everything is code, nothing is clicked.** Terraform/OpenTofu for infrastructure, one
   Dockerfile for the runtime images, GitHub Actions for delivery. A new environment is
   `tofu apply`; an old one is `tofu destroy`.
2. **Immutable infrastructure.** Nothing is patched or deployed to in place; a release is a new
   container image (one per commit, pinned by digest) and a rolling replacement of ECS Fargate
   tasks. There are no servers to manage and no SSH.
3. **Build once, promote the same bytes.** The artifacts tested in staging are the ones that
   reach production; only configuration differs.
4. **Every failure mode has an automatic first response** (health checks, rollback alarms,
   Multi-AZ failover) and a documented human one (`RUNBOOK.md`).
5. **Least privilege everywhere**: per-stage, per-environment IAM roles through OIDC, security
   groups that reference each other instead of CIDR ranges, a database role that cannot run DDL.
6. **Observability is a feature of the release**, not an afterthought: structured logs,
   per-route latency metrics, saturation metrics, release markers and a performance gate in
   the pipeline.

## 2. Tiers

| Tier | Components | Where it runs | Scaling | Failure handling |
|---|---|---|---|---|
| **Edge** | Route 53, CloudFront (TLS, HTTP/3, security headers), AWS WAFv2 (managed rules, rate limits, 100/5 min on login and register), S3 SPA bucket (private, Origin Access Control) | AWS global edge, S3 in the region | Managed, effectively unlimited | Static assets keep serving even if the API tier is down |
| **Application** | ALB, ECS service on **Fargate**: the API container (Node 22 + Express, non-root, read-only root filesystem) | Private subnets, 3 AZs, no public IPs (awsvpc: one ENI per task) | Application Auto Scaling on CPU (50 %) and ALB requests per task (3000/min); production 3 to 12 tasks | Failed health check: task replaced. AZ lost: the other two keep serving |
| **Data** | RDS PostgreSQL 16 (Multi-AZ in production), KMS-encrypted, TLS enforced | Isolated subnets with no route to the internet | Vertical (instance class), storage autoscaling to 1 TB | Synchronous standby, automatic failover (about 1 to 2 minutes), zero data loss |
| **Operations** | "tools" container image run as **one-off ECS tasks**: migrations (started by the deploy), daily dump and a restore proof twice a week (EventBridge Scheduler) | Private subnets, own security group | n/a, nothing runs between jobs | A failed job is retried by the scheduler and raises an alarm; no user traffic depends on it |

Only CloudFront is reachable from the internet. The ALB security group admits the CloudFront
managed prefix list only, and the ALB listener answers 403 unless the request carries a secret
`X-Origin-Verify` header that only CloudFront adds, so the origin cannot be reached around the
WAF even by another CloudFront distribution.

### Network layout

* One VPC per environment (`10.10.0.0/16` production, `10.20.0.0/16` staging), three subnet tiers
  across 3 AZs (2 in staging): **public** (ALB, NAT), **app** (private, egress through NAT or
  VPC endpoints), **data** (no internet route at all).
* S3 gateway endpoint always (ECR image layers come from S3); interface endpoints (ECR API and
  Docker, ECS, Logs, Secrets Manager, Monitoring, SSM messages) in production so that image pulls
  and management traffic never leave the AWS network (`enable_interface_endpoints`, off in
  staging to save cost).
* VPC flow logs to CloudWatch.

## 3. How it is provisioned

```
infra/terraform/bootstrap   once per AWS account (local state): state bucket, artifact bucket, ECR
                            repositories (conduit/api, conduit/tools), GitHub OIDC roles
infra/terraform/<layer>     the PLATFORM, six root modules applied bottom-up, one state each
                            (envs/<env>/<layer>.tfstate), workspace = environment:
                              foundation  KMS key, log groups, SNS topic, ALB log bucket
                              network     VPC, public / app / data subnets, NAT, endpoints, flow logs, SGs
                              database    RDS, parameter group, secrets, AWS Backup, dump bucket
                              cluster     ALB, ECS cluster, IAM roles, deploy-guard alarms, ECS event log
                              entrypoint  CloudFront, WAF, SPA bucket, certificates, DNS
                              operations  metric filters, alarms, dashboard, Logs Insights queries
infra/terraform/service     SERVICE stack, one state per environment: task definitions, the ECS
                            service, autoscaling, job schedules, release parameters (every release)
infra/terraform/<layer>/config/{common.yaml,staging.yml,prod.yml}   values, per layer and environment
infra/terraform/modules/    the building blocks of the layers, plus env (config loader) and
                            upstream (reads the outputs of lower layers, read-only)
ops/docker/Dockerfile       two images per commit: api (the service) and tools (jobs)
```

**Why layers.** Each layer changes at its own pace and has its own blast radius: a change to the
alarms plans and applies only `operations`, never the database. A layer reads what it needs from
the layers below it through their state outputs (`modules/upstream`), and each layer owns its
configuration, so a config change plans only that layer. Layers are applied by the
*Infrastructure* workflow (`ops/scripts/runtime/infra.sh`); a release never touches them.

**Why a separate service stack.** A release should change the version that runs, nothing else.
The service stack is small (task definitions, service, schedules), reads the platform's outputs,
and is applied with the image digests of one commit; it cannot touch the network or the
database. The release that runs is recorded in the service state and in SSM
(`/conduit/<env>/release/*`: current, previous, schema fingerprint), so "what is deployed" is
always answerable, and a rollback is "apply the previous digests".

**The images.** `api` is the compiled API with production dependencies and a Prisma client for
Linux, running as a non-root user under `tini` (so SIGTERM reaches Node and connections drain).
Its entrypoint assembles `DATABASE_URL` from `DB_HOST`, `DB_USER`, `DB_PASSWORD`, ... which ECS
injects from Secrets Manager at task start: no secret is in the image, the task definition or
Terraform variables. `tools` carries the PostgreSQL 16 client, the AWS CLI, the Prisma CLI, the
release's migrations and the backup scripts (`ops/scripts/backup`), so a tools image always
migrates to exactly its own release.

Staging and production are the same code with different `config/` values. Staging is smaller
(2 AZs, 2 tasks of 0.5 vCPU / 1 GB on **Fargate Spot**, single-AZ `db.t4g.micro`, one NAT, no
interface endpoints), has deletion protection off, ECS Exec on for debugging, and can be stopped
overnight (`ops/scripts/runtime/stop.sh`). Both run ARM64 (Graviton) tasks.

## 4. Continuous delivery

![Delivery pipeline](pipeline.png)

| Stage | Trigger | What runs | Gate |
|---|---|---|---|
| **CI** | every branch push (and pull requests from forks) | lint, unit tests, production builds with bundle budgets; **the real release images**: tools image migrates a Postgres service container, api image started read-only through its entrypoint as the least-privilege role and exercised by the Hurl API flow; migration guard (PRs); OpenTofu fmt/validate/tflint on every root; hadolint; shellcheck; actionlint. Changed Terraform layers are planned read-only (`terraform.yml`) | all green |
| **Publish** | same run, after CI | build and push the `api` and `tools` images once (ARM64, GitHub Actions layer cache; tags = commit sha and git tree hash, immutable, scanned on push; skipped if they exist); package the SPA; SBOM | images and artifacts exist |
| **Staging** | same run, after publish | `deploy.sh staging <sha>`: migration task only if the schema changed, rolling ECS deployment, frontend, smoke test; then the Hurl core flow (blocking), the full spec suite and Playwright (report-only), k6 with the regression gate (when `PERF_ENABLED`) | deploy, smoke and core flow |
| **Main** | merge to `main` | the branch build is found by git tree hash and given the main sha (same digests); nothing is rebuilt or deployed | artifacts exist |
| **Version** | tag `vX.Y.Z` on a main commit | ECR tag `vX.Y.Z` on the same digests, GitHub Release | tag is on main |
| **Production** | *Deploy* workflow, a tag, **manual approval** (only when `ENABLE_PRODUCTION=true`) | RDS snapshot, migration task if needed, rolling deployment, frontend, smoke test; automatic rollback on failure | reviewers, alarms during rollout |

Pull requests from branches of this repository skip the test jobs: the push run already tested
the same commit and its checks show on the pull request.

### Zero-downtime rollout

`ops/scripts/deploy/deploy.sh <env> <sha>` is the single entry point (CI and humans use the same
script):

1. Resolve the commit's images to **digests** in ECR (tags are never deployed); read the running
   release from SSM Parameter Store (this is the rollback target).
2. Check that the six platform layers are applied (it never applies them itself).
3. Take a manual RDS snapshot (production).
4. **Migrate only if needed**: the schema fingerprint (git ids of the migrations folder and
   `roles.sql`) is compared with the one recorded in SSM by the last migration; when it is the
   same, the step is skipped. Otherwise apply the service stack with the **new tools image only**
   (the API keeps running the old release), run the migration as a one-off ECS task in the
   private subnets and check its exit code (no database port open to CI, no bastion).
5. Apply the service stack with the new API image: a new task definition revision starts an
   **ECS rolling deployment** with a **100 % healthy floor and 200 % surge**, so capacity never
   drops. Each new task must pass its container health check and the ALB health check before an
   old task is drained (30 s deregistration delay, matching the API's graceful shutdown).
6. **Automatic rollback inside the deployment**: the ECS deployment circuit breaker (tasks that
   cannot become healthy) and two CloudWatch alarms (5xx rate and p99 latency) attached as
   deployment alarms roll the service back by themselves.
7. `wait-ecs-deployment.sh` waits for completion and fails if ECS rolled back; the frontend of
   the release is published; `smoke-test.sh` then samples 40 responses and requires every one to carry the new release in
   `x-app-version`, checks the SPA, API, security headers and that the ALB refuses direct access.
8. If anything fails, `deploy.sh` re-applies the previous digests and frontend (exit code 1),
   so Terraform state and reality agree again, and tells you loudly if even that fails (exit
   code 3). The same script with the previous release is the manual rollback (*Deploy* workflow,
   "rollback" ticked).

**Migrations are expand/contract.** Old and new code run side by side against one schema for
the duration of a rollout, so a migration may add but not remove or rename. CI enforces this
(`check-migrations.sh` fails on `DROP`, `RENAME`, `SET NOT NULL`, ... unless the commit says
`[destructive-migration-ok]`). The destructive half ships in the *next* release. This is also
why a rollback never needs a database rollback.

**Frontend** assets are fingerprinted and uploaded first with immutable cache headers;
`index.html` is switched last (`no-cache`) and CloudFront is invalidated for it. Old chunks
stay for 14 days so open browser tabs keep working through a deploy.

### Catching performance regressions

Two independent mechanisms (`ops/tests/perf/`):

* **Absolute SLOs** in the k6 script (global p95/p99, per-endpoint p95, error rate, dropped
  iterations). The load is an *open model* (constant arrival rate), so a slow server shows up
  as high latency instead of silently throttling the test (coordinated omission).
* **Relative regression gate** (`compare_perf.py`): each endpoint's p95 is compared with the
  **median of the previous 10 runs** of the same environment, stored in S3. It fails when an
  endpoint is both more than 20 % and more than 25 ms slower, or the error rate rises by more
  than 0.5 percentage points. A run is added to the baseline only if it passed, so a regression
  can never become the new normal. With fewer than 3 recorded runs the gate reports without
  failing (there is no baseline yet); the absolute SLOs still apply.

`ops/tests/perf/selftest.sh` proves the gate works: against a mock API it passes three
healthy runs, a fourth healthy run, then fails a run with 80 ms added to `/api/articles` (it
names `list_articles`, `get_article`, `get_comments`, `list_by_tag`) and checks that the
regressed run did not enter the baseline. It runs on pull requests when `PERF_ENABLED` is on;
the staging load test is built and switched off for now, while the functional checks settle.
Results are also published as `Conduit/Perf` metrics, so the dashboard shows load-test p95 per
release over time.

The frontend has a second, static guard: Angular production **bundle budgets** fail the build
when the bundle grows.

## 5. Observability

**Logs: every tier, none only on hosts.** Containers write JSON lines to stdout; the `awslogs`
driver ships them, so nothing is ever only on a machine (Fargate tasks have no host to log in to).

| Source | Log group / location | Retention (prod; staging 30 d, ALB 60 d) |
|---|---|---|
| API (access, runtime, slow queries; JSON) | `/conduit/<env>/app` | 90 days |
| ECS task, service and deployment events (why a task stopped) | `/aws/events/conduit/<env>/ecs` | 90 days |
| Tools tasks (migrations, backups, restore proof) | `/conduit/<env>/ops` | 90 days |
| PostgreSQL server log + upgrade log | `/aws/rds/instance/conduit-<env>-pg/...` | 90 days |
| CloudFront access log | `/conduit/<env>/cloudfront` | 90 days |
| WAF decisions | `aws-waf-logs-conduit-<env>` | 90 days |
| ALB access log | S3 `conduit-<env>-logs-<account>` | 400 days |
| VPC flow log | `/conduit/<env>/vpc-flow` | 90 days |

From a terminal: `ops/scripts/runtime/logs.sh <env> app --errors --since 30m --follow`, or
Logs Insights with the saved queries Terraform creates (slowest routes, 5xx and errors, trace
a request id, slow SQL, auth failures by path, backup and migration runs, WAF blocks).

**Metrics and history.**

* *Application*: metric filters turn the JSON access log into `Conduit/App` metrics: request
  count, 4xx/5xx, latency average, p50/p95/p99, **per-route latency** (route pattern as a
  dimension: low cardinality), slow queries, event-loop lag, heap.
* *Containers*: ECS service CPU and memory utilisation (`AWS/ECS`); Container Insights per-task
  metrics in production.
* *Platform*: ALB, ECS, CloudFront, WAF, RDS metrics; RDS **Performance Insights** (31 days) and
  Enhanced Monitoring for per-query and per-process analysis.
* *Delivery*: `Conduit/Deploy` (Deployments, Rollbacks), `Conduit/Perf` (load-test p95 and error
  rate per release), `Conduit/Backup` (dump success, size, duration, restore verified).
* CloudWatch keeps metrics for 15 months (1-minute data for 15 days, then rolled up to 5-minute
  and 1-hour), enough for trend and capacity analysis.

One CloudWatch **dashboard per environment** (traffic, latency percentiles, slowest routes,
API tasks, Node process, RDS, slow queries, CloudFront/WAF, backups, deploys, load-test history),
and **17 alarms** routed through SNS: unhealthy targets, healthy tasks below minimum, CPU, memory,
event-loop lag, slow queries, **anomaly detection on p95 latency**, RDS CPU / storage /
memory / connections / read and write latency, **missing daily dump**, **missing restore
proof**, and the two deployment-guard alarms. Backup alarms treat *missing data as breaching*:
if the job silently stops running, you hear about it.

An independent **synthetic probe** (GitHub Actions, every 15 minutes) calls the public URL,
so an outage of AWS monitoring itself is still noticed.

## 6. Backups and disaster recovery

| Layer | What | Frequency | Retention | Purpose |
|---|---|---|---|---|
| RDS automated backups + PITR | whole instance, transaction logs | continuous | 35 days (staging 1) | oops, bad migration: restore to any second |
| AWS Backup | RDS snapshots in a KMS vault, copied to a vault in a second region when `enable_dr_copy` is on | daily + monthly | 35 / 365 days in production (staging 7 / 90); vault lock in production | independent of the RDS lifecycle; optional cross-region copy |
| Logical dump | `pg_dump` (custom format) to a versioned SSE-KMS S3 bucket, replicated cross-region when `enable_dr_copy` is on | daily 01:30 UTC | lifecycle policy | portable across PostgreSQL versions; restorable anywhere |
| **Restore proof** | latest dump restored into a scratch database, sanity-checked, dropped | twice a week (Sun, Wed) | n/a | a backup that is not restored is a hope |
| Everything else | images, release artifacts and the SPA are rebuilt from git (images also kept in ECR); logs have their own retention | n/a | n/a | no other mutable storage exists |

| Scenario | Automatic response | RPO | RTO |
|---|---|---|---|
| Task dies | ECS replaces it, ALB routes around it | 0 | about 1 min, no user impact |
| AZ lost | two AZs keep serving; RDS fails over | 0 | 1 to 2 min for the database |
| Bad release | circuit breaker / guard alarms roll the deployment back; or *Deploy* with "rollback" | 0 | minutes |
| Bad migration / data deletion | none: a human decides | seconds (PITR) | restore time, about 30 min plus swap |
| Region lost | none: a documented drill (needs `enable_dr_copy`) | up to 24 h with copies on (daily dump / AWS Backup copy); not covered with copies off | hours: push the images to the DR region, `deploy.sh` (first deployment), restore the replicated dump |

**Region choice.** Nothing in the code is tied to one region: the `AWS_REGION` repository
variable is the single switch (workflows, `deploy.sh`, ECR and the Terraform backend all use
it), and only the edge pieces CloudFront requires stay in `us-east-1`. The demo account is an AWS
Free plan account that may only use regional services in its home region, `eu-north-1`, so it
runs with `enable_dr_copy = false`: every backup layer above stays in `eu-north-1`, and losing
the whole region is an accepted risk for this deployment. On an unrestricted account, setting
`enable_dr_copy = true` and a `dr_region` turns the cross-region copies back on without other
changes.

The DR rebuild is a documented, manual procedure that has not been rehearsed yet (see
`RUNBOOK.md`, "Disaster recovery drill", which lists the known gaps). Making it faster (ECR cross-region replication, a pilot-light stack) is listed under
*next steps*.

## 7. Security

* **Identity.** No long-lived AWS keys anywhere: GitHub OIDC with four roles
  (`plan`, `build`, `staging`, `production`) whose trust policies are pinned to the repository
  and to the pull-request / main-branch / GitHub-environment subject. The production role can
  only be assumed by a job that passed the production environment's approval. Each deploy
  policy is scoped to one environment's resources and carries an explicit `Deny` on resources
  tagged for the other environment.
* **Secrets.** Secrets Manager (RDS-managed master password, generated app-DB password,
  generated JWT secret), encrypted with a per-environment KMS key. The ECS agent injects them
  into the API container at start with the execution role; the tools jobs fetch them with their
  task role. Nothing sensitive lives in images, task definitions, Terraform variables, the
  repository or CI logs. The API refuses to start in production without
  `JWT_SECRET`.
* **Network.** Single public entry point, WAF, origin lock-down, tier-to-tier security-group
  references, isolated database subnets, VPC endpoints, no SSH (ECS Exec gives audited shells
  through SSM when really needed; on in staging only).
* **Workloads.** Fargate: no host OS to patch or log in to (AWS patches the platform). Slim
  Debian base images rebuilt with every release, non-root user, read-only root filesystem for the
  API, no privileged mode, separate IAM roles for the ECS agent, the API and the jobs (the API's
  task role can do nothing but ECS Exec). Images are scanned on push in ECR and immutable.
* **Data.** Encryption at rest everywhere (KMS), TLS 1.2+ to users and `rds.force_ssl` to the
  database, versioned buckets, deletion protection, vault lock on backups.
* **Application database role.** `conduit_app` cannot run DDL, has statement and lock timeouts
  and a connection limit; migrations run as the owner from a tools task.
* **Supply chain.** CycloneDX SBOM per release, ECR image scanning, `npm audit` and hadolint in
  CI, Dependabot for actions, npm, Docker and Terraform, CodeQL on a schedule.

Accepted trade-offs (documented so they are decisions, not oversights): no IAM permissions
boundary on the deploy roles; the PR `plan` role can read Terraform state (needed to plan) and
therefore sees state contents; GitHub Actions are pinned to major versions, not commit SHAs
(Dependabot keeps them current); one AWS account holds both environments, separated by IAM
and tags (a stronger isolation is one account per environment).

## 8. Scaling

* **Horizontal (application)**: target tracking adds tasks at 50 % CPU or 3000 requests/min
  per task, within 3 to 12 (a new task serves in about a minute). `ops/scripts/runtime/scale.sh` is the manual override for
  planned events.
* **Vertical (database)**: change `db_instance_class` and deploy (Multi-AZ makes it a
  failover-length blip); storage grows automatically. Read replicas are the next step when
  read load dominates; the app would need a read/write split.
* **What breaks first**: PostgreSQL connections (each Node process pools them; the
  `rds-connections-high` alarm and the `conduit_app` connection limit are the early warning;
  RDS Proxy is the answer), then database CPU on the list-articles query.
* **Edge**: CloudFront absorbs static traffic; WAF rate limits bound abusive clients.

## 9. Cost (order of magnitude)

Rough monthly list-price estimates for eu-north-1, as I recall AWS pricing (Fargate about
0.040 USD per vCPU-hour and 0.0044 USD per GB-hour on x86), not a quote; verify with the AWS
Pricing Calculator before committing.

| Item | Production | Staging |
|---|---|---|
| API tasks (3 x 1 vCPU / 2 GB / 2 x 0.5 vCPU / 1 GB) | about 110 USD | about 35 USD |
| Tools jobs (minutes a day), ECR storage | about 2 USD | about 2 USD |
| RDS (`db.m6g.large` Multi-AZ + 100 GB gp3 / `db.t4g.micro`) | about 280 USD | about 15 USD |
| NAT gateways (3 / 1) + traffic | about 105 USD+ | about 35 USD+ |
| VPC interface endpoints (optional, 7 services x 3 AZs) | about 170 USD | 0 |
| ALB | about 25 USD | about 20 USD |
| CloudFront + WAF | about 20 to 60 USD | about 10 USD |
| CloudWatch (logs, custom metrics, dashboard, alarms, Container Insights in production) | about 50 to 110 USD | about 20 USD |
| Backups, S3, KMS, Secrets Manager, public IPv4 | about 30 to 50 USD | about 15 USD |
| **Total** | **about 800 to 900 USD** | **about 150 to 170 USD** |

**The live staging setup** (estimated from list prices, December 2026): about 4.1 USD a day on on-demand Fargate,
about 3.4 USD a day with Fargate Spot (about 100 USD a month), about 2.7 USD a day while stopped
with `stop.sh --stop-db` (NAT, ALB, WAF and CloudWatch keep running). ECR storage is bounded by
the lifecycle policy (versions kept, newest 20 builds).

Biggest levers: turn interface endpoints off (about 170 USD, trading some isolation for NAT
traffic), use a single NAT, Compute Savings Plans on the steady task base, ARM64 (Graviton) tasks
(`cpu_architecture`, about 20 % cheaper; in use), Fargate Spot for staging (`use_fargate_spot`; in use), stop or
destroy staging when idle. Compared with the EC2 design this replaced, Fargate removes the
always-on ops node and is about 20 % cheaper on the app tier when tasks are sized to the load;
sized like-for-like with the old instances it would cost slightly more. The database, NAT,
load balancer and CloudWatch dominate either way.

## 10. Decisions and alternatives

| Decision | Why | Alternative and when I would switch |
|---|---|---|
| **ECS on Fargate** rather than EC2 or Kubernetes | No servers or OS to patch, per-task IAM and security groups, releases are image builds (minutes, not image bakes), native rolling deployments with circuit breaker and alarm rollback; one small service does not justify a Kubernetes control plane | EKS with Argo CD (pull-based GitOps) once there are many services or a platform team |
| **Six platform layers + a per-release service stack** | Small blast radius per change, per-layer config and state; a release can only change task definitions and the service; fast applies; the deployed version is in state; rollback = previous digests | Terraform for infrastructure + `aws ecs update-service` (or ecspresso) for releases, when release speed matters more than having the version in state |
| **Terraform + Dockerfile** rather than Chef/Puppet/Ansible | With Fargate there is no host to configure: the Dockerfile is the configuration of the runtime, Terraform of everything else, both versioned and reviewed | Ansible (or similar) comes back if EC2 hosts do |
| **CloudWatch** for logs, metrics, dashboards | Zero extra infrastructure, native alarms and anomaly detection, IAM-integrated | Prometheus + Grafana + Loki when cost per GB or cross-cloud views dominate; the JSON log contract makes the move mechanical |
| **CloudFront in front of everything** | One TLS/WAF/caching edge, SPA offload, origin lock-down | ALB-only is simpler but loses edge protection and static offload |
| **ECS rolling deployment + guard alarms** rather than blue/green or canary | Capacity-preserving, built into ECS, automatic rollback, cheap | ECS blue/green (CodeDeploy or native) or weighted target groups when you need canary traffic shifting by percentage |
| **Expand/contract migrations** | Makes rolling updates and rollbacks safe | Maintenance windows (accepting downtime) |
| **Terraform/OpenTofu** | Declarative, reviewable plans, one tool for every AWS resource | CloudFormation/CDK if the team is AWS-only |
| **Jobs as one-off ECS tasks** rather than a bastion, CI database access or an always-on ops server | Migrations and backups run next to the database from the release's own image, no inbound access, nothing running (or costing) between jobs | Lambda for very short jobs; AWS Backup alone if logical dumps are not needed |

## 11. Next steps

1. Deploy production (needs a domain), with required reviewers on the GitHub environment.
2. Turn the k6 regression gate back on for staging; close the spec gaps of the vendored app so
   the full Hurl and Playwright suites can block.
3. Shorter rollouts: CodeDeploy / ECS blue-green, or a shorter deployment-alarm watch window
   (today about 5 minutes of each deploy).
4. RDS Proxy; a read replica (or Aurora) behind a read-only connection string.
5. CDN: cache anonymous API reads (articles, tags) for a short TTL, Origin Shield, CloudFront VPC
   origin (internal ALB), origin failover for the SPA.
6. Split app and infrastructure repositories: the app repo publishes images and a release
   manifest; the infra repo holds `versions/<env>.yml` and deploys on change (Argo CD-ready).
7. At larger scale: EKS + Karpenter with Argo CD, Savings Plans / Reserved capacity on the base,
   OpenTelemetry with Grafana or OpenSearch, Cloudflare as a single edge if bot or DDoS pressure
   requires it.
8. On an account that allows a second region: turn on `enable_dr_copy`, ECR cross-region
   replication, and rehearse the DR drill quarterly.
9. Pin Actions to commit SHAs; add IAM permission boundaries to the deploy roles; fix the legacy
   lint findings in the vendored backend.

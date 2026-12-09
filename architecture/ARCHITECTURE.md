# Architecture

![Runtime architecture](architecture.png)

*(source: `build_diagrams.py` generates `architecture.svg` / `.png` and `pipeline.svg` / `.png`)*

The application (RealWorld "Conduit": Angular SPA + Express/Prisma API + PostgreSQL) is
deliberately ordinary. The design effort went into everything around it: how it is provisioned,
shipped, observed, protected and recovered.

## 1. Principles

1. **Everything is code, nothing is clicked.** Terraform/OpenTofu for infrastructure, Packer +
   Ansible for the machine image, GitHub Actions for delivery. A new environment is
   `tofu apply`; an old one is `tofu destroy`.
2. **Immutable infrastructure.** Nodes are never patched or deployed to; a release is a new
   machine image (one per commit) and a rolling replacement. There is no SSH.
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
| **Application** | ALB, Auto Scaling Group of immutable Amazon Linux 2023 nodes running Node 22 + Express under systemd | Private subnets, 3 AZs, no public IPs | Target tracking on CPU (50 %) and ALB requests per target (3000/min); production 3 to 12 nodes | Failed health check: node replaced. AZ lost: the other two keep serving |
| **Data** | RDS PostgreSQL 16 (Multi-AZ in production), KMS-encrypted, TLS enforced | Isolated subnets with no route to the internet | Vertical (instance class), storage autoscaling to 1 TB | Synchronous standby, automatic failover (about 1 to 2 minutes), zero data loss |
| **Operations** | One "ops" node (an ASG of 1, so it self-heals) | Private subnet | n/a | Runs migrations, daily dumps, weekly restore proof; losing it affects no user traffic |

Only CloudFront is reachable from the internet. The ALB security group admits the CloudFront
managed prefix list only, and the ALB listener answers 403 unless the request carries a secret
`X-Origin-Verify` header that only CloudFront adds, so the origin cannot be reached around the
WAF even by another CloudFront distribution.

### Network layout

* One VPC per environment (`10.10.0.0/16` production, `10.20.0.0/16` staging), three subnet tiers
  across 3 AZs (2 in staging): **public** (ALB, NAT), **app** (private, egress through NAT or
  VPC endpoints), **data** (no internet route at all).
* S3 gateway endpoint always; interface endpoints (SSM, Logs, Secrets Manager, Monitoring,
  Auto Scaling) in production so that management traffic never leaves the AWS network
  (`enable_interface_endpoints`, off in staging to save cost).
* VPC flow logs to CloudWatch. IMDSv2 only on every instance.

## 3. How it is provisioned

```
infra/terraform/bootstrap   once per AWS account: state bucket, artifact bucket, GitHub OIDC roles,
                            Packer build network
infra/terraform/envs/*      one root module per environment (state key per env)
infra/terraform/modules/    foundation  KMS CMK, log groups, SNS topic, ALB log bucket
                            network     VPC, subnets, NAT, endpoints, flow logs, all security groups
                            database    RDS, parameter group, secrets
                            compute     ALB, launch templates, ASGs, scaling policies, IAM, deploy-guard alarms
                            edge        CloudFront, WAF, SPA bucket, certificates, DNS
                            monitoring  metric filters, alarms, dashboard, Logs Insights queries
                            backup      AWS Backup vaults + plans, dumps bucket, optional cross-region copies
                            platform    composes the above (staging and production differ only in variables)
infra/packer + infra/ansible  one AMI per commit
```

The machine image contains the operating-system hardening, Node, the CloudWatch agent and the
release itself. At boot a small script (`conduit-bootstrap`) reads the role from
`/etc/conduit/node.env` (written by Terraform user data, containing secret *ARNs* and bucket
names, never secrets), fetches the secrets from Secrets Manager, starts the service and
**only then** lets the instance be considered healthy: it calls `/health/ready` (which touches
the database) and otherwise marks itself `Unhealthy` so Auto Scaling replaces it.

Staging and production are the same code with different variable files. Staging is smaller
(2 AZs, `t3.small`, single-AZ `db.t4g.micro`, one NAT), has deletion protection off and can be
stopped overnight (`ops/scripts/runtime/stop.sh`).

## 4. Continuous delivery

![Delivery pipeline](pipeline.png)

| Stage | Trigger | What runs | Gate |
|---|---|---|---|
| **CI** | every pull request | lint, unit tests, production builds with bundle budgets; **the real release tarball** started against a Postgres service container as the least-privilege role and exercised by the RealWorld Hurl API suite; migration guard; Terraform fmt/validate/tflint; Ansible lint; shellcheck; actionlint; read-only `terraform plan` posted on the PR; performance-gate self-test | all green to merge |
| **Build** | push to `main` | package API + SPA + migrations once; SBOM; Packer + Ansible bake the AMI (skipped if it exists) | artifacts and AMI exist |
| **Staging** | after build | migrate, rolling deploy, smoke test, Hurl suite, Playwright e2e against the deployed URL, k6 load test with the regression gate | every step |
| **Production** | after staging, **manual approval** | RDS snapshot, migrate, rolling deploy, smoke test, frontend, post-deploy smoke; automatic rollback on failure | alarms during rollout |

### Zero-downtime rollout

`ops/scripts/deploy/deploy.sh <env> <sha>` is the single entry point (CI and humans use the same
script):

1. Resolve the AMI baked for the commit; read the currently running release from SSM Parameter
   Store (this is the rollback target).
2. Take a manual RDS snapshot (production).
3. Run migrations on the ops node through SSM Run Command (no SSH, no database port open to CI).
4. `tofu apply` with the new AMI: Terraform creates a new launch-template version and the ASG
   starts an **instance refresh**: replace-then-retire with a **100 % healthy floor and up to
   200 % surge**, so capacity never drops during a deploy. Each new node must pass the boot-time
   readiness gate and the ALB health check (with slow start) before an old node is retired.
5. **Automatic rollback inside the refresh**: two CloudWatch alarms (5xx rate and p99 latency)
   are attached as the refresh's rollback triggers.
6. `wait-instance-refresh.sh` waits for completion; `smoke-test.sh` then samples 40 responses and
   requires every one to carry the new release in `x-app-version`, checks the SPA, API, security
   headers and that the ALB refuses direct access.
7. If anything fails, `deploy.sh` re-applies the previous AMI (exit code 1) and tells you
   loudly if even that fails (exit code 3).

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
regressed run did not enter the baseline. It runs on every pull request.
Results are also published as `Conduit/Perf` metrics, so the dashboard shows load-test p95 per
release over time.

The frontend has a second, static guard: Angular production **bundle budgets** fail the build
when the bundle grows.

## 5. Observability

**Logs: every tier, none only on hosts.**

| Source | Log group / location | Retention (prod) |
|---|---|---|
| API (access, runtime, slow queries; JSON) | `/conduit/<env>/app` | 90 days |
| OS (messages, audit, cloud-init) | `/conduit/<env>/system` | 90 days |
| Ops node (migrations, backups, restore proof) | `/conduit/<env>/ops` | 90 days |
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
* *Host*: CloudWatch agent (memory, disk, per ASG).
* *Platform*: ALB, ASG, CloudFront, WAF, RDS metrics; RDS **Performance Insights** (31 days) and
  Enhanced Monitoring for per-query and per-process analysis.
* *Delivery*: `Conduit/Deploy` (Deployments, Rollbacks), `Conduit/Perf` (load-test p95 and error
  rate per release), `Conduit/Backup` (dump success, size, duration, restore verified).
* CloudWatch keeps metrics for 15 months (1-minute data for 15 days, then rolled up to 5-minute
  and 1-hour), enough for trend and capacity analysis.

One CloudWatch **dashboard per environment** (traffic, latency percentiles, slowest routes,
fleet, Node process, RDS, slow queries, CloudFront/WAF, backups, deploys, load-test history),
and **18 alarms** routed through SNS: unhealthy hosts, in-service below minimum, CPU, memory,
disk, event-loop lag, slow queries, **anomaly detection on p95 latency**, RDS CPU / storage /
memory / connections / read and write latency, **missing daily dump**, **missing weekly restore
proof**, and the two deployment-guard alarms. Backup alarms treat *missing data as breaching*:
if the job silently stops running, you hear about it.

An independent **synthetic probe** (GitHub Actions, every 15 minutes) calls the public URL,
so an outage of AWS monitoring itself is still noticed.

## 6. Backups and disaster recovery

| Layer | What | Frequency | Retention | Purpose |
|---|---|---|---|---|
| RDS automated backups + PITR | whole instance, transaction logs | continuous | 35 days | oops, bad migration: restore to any second |
| AWS Backup | RDS snapshots in a KMS vault, copied to a vault in a second region when `enable_dr_copy` is on | daily + monthly | 35 days / 365 days; vault lock in production | independent of the RDS lifecycle; optional cross-region copy |
| Logical dump | `pg_dump` (custom format) to a versioned SSE-KMS S3 bucket, replicated cross-region when `enable_dr_copy` is on | daily 01:30 UTC | lifecycle policy | portable across PostgreSQL versions; restorable anywhere |
| **Restore proof** | latest dump restored into a scratch database, sanity-checked, dropped | weekly | n/a | a backup that is not restored is a hope |
| Everything else | AMIs, release artifacts and the SPA are rebuilt from git; logs have their own retention | n/a | n/a | no other mutable storage exists |

| Scenario | Automatic response | RPO | RTO |
|---|---|---|---|
| Instance dies | ASG replaces it, ALB routes around it | 0 | about 3 min, no user impact |
| AZ lost | two AZs keep serving; RDS fails over | 0 | 1 to 2 min for the database |
| Bad release | alarms during the refresh trigger rollback; or `rollback.yml` | 0 | minutes |
| Bad migration / data deletion | none: a human decides | seconds (PITR) | restore time, about 30 min plus swap |
| Region lost | none: a documented drill (needs `enable_dr_copy`) | up to 24 h with copies on (daily dump / AWS Backup copy); not covered with copies off | hours: bake or copy the AMI into the DR region, `deploy.sh` with first-deploy, restore the replicated dump |

**Region choice.** Nothing in the code is tied to one region: the `AWS_REGION` repository
variable is the single switch (workflows, `deploy.sh`, Packer and the Terraform backend all read
it), and only the edge pieces CloudFront requires stay in `us-east-1`. The demo account is an AWS
Free plan account that may only use regional services in its home region, `eu-north-1`, so it
runs with `enable_dr_copy = false`: every backup layer above stays in `eu-north-1`, and losing
the whole region is an accepted risk for this deployment. On an unrestricted account, setting
`enable_dr_copy = true` and a `dr_region` turns the cross-region copies back on without other
changes.

The DR rebuild is a documented, manual procedure that has not been rehearsed yet (see
`RUNBOOK.md`, "Disaster recovery drill", which lists the known gaps). Making it faster (AMI copy to the DR region in the pipeline, a pilot-light
stack) is listed under *next steps*.

## 7. Security

* **Identity.** No long-lived AWS keys anywhere: GitHub OIDC with four roles
  (`plan`, `build`, `staging`, `production`) whose trust policies are pinned to the repository
  and to the pull-request / main-branch / GitHub-environment subject. The production role can
  only be assumed by a job that passed the production environment's approval. Each deploy
  policy is scoped to one environment's resources and carries an explicit `Deny` on resources
  tagged for the other environment.
* **Secrets.** Secrets Manager (RDS-managed master password, generated app-DB password,
  generated JWT secret), encrypted with a per-environment KMS key. Instances
  receive ARNs, fetch at boot and write to a root-only file; nothing sensitive lives in user
  data, AMIs, the repository or CI logs. The API refuses to start in production without
  `JWT_SECRET`.
* **Network.** Single public entry point, WAF, origin lock-down, tier-to-tier security-group
  references, isolated database subnets, VPC endpoints, no SSH (sshd is masked in the image;
  Session Manager gives audited shells when really needed).
* **Hosts.** Minimal image with all security updates applied at bake time (nodes are replaced,
  never patched in place), sysctl hardening, auditd rules, no
  core dumps, hardened systemd unit (no new privileges, read-only system, private tmp),
  IMDSv2.
* **Data.** Encryption at rest everywhere (KMS), TLS 1.2+ to users and `rds.force_ssl` to the
  database, versioned buckets, deletion protection, vault lock on backups.
* **Application database role.** `conduit_app` cannot run DDL, has statement and lock timeouts
  and a connection limit; migrations run as the owner from the ops node.
* **Supply chain.** CycloneDX SBOM per release, `npm audit` in CI, Dependabot for actions,
  npm, pip and Terraform, CodeQL on a schedule.

Accepted trade-offs (documented so they are decisions, not oversights): no IAM permissions
boundary on the deploy roles; the PR `plan` role can read Terraform state (needed to plan) and
therefore sees state contents; GitHub Actions are pinned to major versions, not commit SHAs
(Dependabot keeps them current); one AWS account holds both environments, separated by IAM
and tags (a stronger isolation is one account per environment).

## 8. Scaling

* **Horizontal (application)**: target tracking adds nodes at 50 % CPU or 3000 requests/min
  per node, within 3 to 12. `ops/scripts/runtime/scale.sh` is the manual override for
  planned events.
* **Vertical (database)**: change `db_instance_class` and deploy (Multi-AZ makes it a
  failover-length blip); storage grows automatically. Read replicas are the next step when
  read load dominates; the app would need a read/write split.
* **What breaks first**: PostgreSQL connections (each Node process pools them; the
  `rds-connections-high` alarm and the `conduit_app` connection limit are the early warning;
  RDS Proxy is the answer), then database CPU on the list-articles query.
* **Edge**: CloudFront absorbs static traffic; WAF rate limits bound abusive clients.

## 9. Cost (order of magnitude)

Rough monthly list-price estimates for an EU region (prepared for eu-west-1; eu-north-1, used
by the demo account, is similar or slightly cheaper), as I recall AWS pricing, not a quote; verify
with the AWS Pricing Calculator before committing.

| Item | Production | Staging |
|---|---|---|
| App nodes (3 x `m6i.large` / 2 x `t3.small`) | about 235 USD | about 30 USD |
| Ops node (`t3.small`) | about 15 USD | about 15 USD |
| RDS (`db.m6g.large` Multi-AZ + 100 GB gp3 / `db.t4g.micro`) | about 280 USD | about 15 USD |
| NAT gateways (3 / 1) + traffic | about 105 USD+ | about 35 USD+ |
| VPC interface endpoints (optional, 7 services x 3 AZs) | about 170 USD | 0 |
| ALB | about 25 USD | about 22 USD |
| CloudFront + WAF | about 20 to 60 USD | about 10 USD |
| CloudWatch (logs, custom metrics, dashboard, alarms) | about 40 to 100 USD | about 15 USD |
| Backups, S3, KMS, Secrets Manager | about 20 to 40 USD | about 5 USD |
| **Total** | **about 900 to 1,050 USD** | **about 150 to 190 USD** |

Biggest levers: turn interface endpoints off (about 170 USD, trading some isolation for NAT
traffic), use a single NAT, Savings Plans on the steady 3-node base, stop staging overnight
(`stop.sh`).

## 10. Decisions and alternatives

| Decision | Why | Alternative and when I would switch |
|---|---|---|
| **EC2 + immutable AMIs** rather than containers | The workload is one process; AMIs give a smaller moving-part count, no registry/cluster to operate, and the same rollout semantics (ASG instance refresh) | ECS/Fargate or EKS once there are many services or a platform team |
| **CloudWatch** for logs, metrics, dashboards | Zero extra infrastructure, native alarms and anomaly detection, IAM-integrated | Prometheus + Grafana + Loki when cost per GB or cross-cloud views dominate; the JSON log contract makes the move mechanical |
| **CloudFront in front of everything** | One TLS/WAF/caching edge, SPA offload, origin lock-down | ALB-only is simpler but loses edge protection and static offload |
| **Instance refresh + guard alarms** rather than blue/green or canary | Capacity-preserving, built into ASG, automatic rollback, cheap | CodeDeploy or weighted target groups when you need canary traffic shifting by percentage |
| **Expand/contract migrations** | Makes rolling updates and rollbacks safe | Maintenance windows (accepting downtime) |
| **Terraform/OpenTofu + Packer + Ansible** | Declarative infrastructure; Ansible handles OS configuration where Terraform is weak | CloudFormation/CDK if the team is AWS-only |
| **Ops node over a bastion/CI database access** | Migrations and backups run next to the database, reached via SSM, no inbound access | AWS Backup + ECS tasks / Lambda for the same jobs |

## 11. Next steps

1. Run the pipeline end to end in a real account (see "Verification status" in the README) and commit
   `.terraform.lock.hcl`.
2. On an account that allows a second region: turn on `enable_dr_copy`, copy AMIs to the DR region in the build job and rehearse the DR drill quarterly.
3. RDS Proxy; a read replica behind a read-only connection string.
4. Canary stage (weighted target groups) between staging and full production.
5. Fix the legacy lint findings in the vendored backend and turn those rules back into errors.
6. Pin Actions to commit SHAs; add IAM permission boundaries to the deploy roles.

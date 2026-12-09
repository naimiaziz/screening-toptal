# Conduit: scalable, secure continuous delivery on AWS

A production-style delivery platform for a full-stack web application. The application is the
[RealWorld](https://github.com/gothinkster/realworld) "Conduit" blog (Angular + Express/Prisma +
PostgreSQL); the work is everything around it: infrastructure as code, an immutable-container-image
deployment pipeline with automatic rollback, a performance-regression gate, centralised logs and
metrics, tested backups and a least-privilege security model.

![Architecture](architecture/architecture.png)

* **Interview deck:** `architecture/Conduit-CD-architecture.pptx` (speaker notes included)
* **Design document:** [`architecture/ARCHITECTURE.md`](architecture/ARCHITECTURE.md)
* **Operations:** [`RUNBOOK.md`](RUNBOOK.md)
* **Pipeline diagram:** [`architecture/pipeline.png`](architecture/pipeline.png)
* Original RealWorld README: [`UPSTREAM_README.md`](UPSTREAM_README.md). Changes to the
  vendored apps: [`apps/CHANGES.md`](apps/CHANGES.md)

## Requirements and where they are met

| Requirement | Implementation |
|---|---|
| Architecture in tiers (application, database, ...) | Edge (CloudFront, WAF, S3), application (ALB + ECS Fargate service in private subnets), data (RDS in isolated subnets), operations jobs as one-off/scheduled Fargate tasks. [ARCHITECTURE.md, section 2](architecture/ARCHITECTURE.md) |
| Entire architecture provisioned with a tool | Terraform/OpenTofu (`infra/terraform`: bootstrap, 8 modules, a platform stack per environment and a per-release `service` stack) for all infrastructure; a multi-stage Dockerfile (`ops/docker`) for the `api` and `tools` images |
| Deployment and test execution fully automated | `.github/workflows/ci.yml` (every PR), `deploy.yml` (every merge: build + push images, staging, tests, production), `rollback.yml`; one script, `ops/scripts/deploy/deploy.sh`, does the rollout for both |
| Catch performance regressions (bonus) | k6 load test with absolute SLOs plus a relative gate against the rolling median of past runs (`ops/tests/perf`), a self-test that proves the gate catches an injected slowdown, Angular bundle budgets |
| Database and mutable storage backed up at least daily | RDS PITR (35 d), AWS Backup daily + monthly, daily `pg_dump` to a versioned S3 bucket (cross-region copies optional with `enable_dr_copy`; off on this single-region account), **weekly automated restore proof**. All other storage is rebuilt from git |
| All relevant logs for all tiers, not only on hosts | CloudWatch Logs for API tasks, ops jobs, ECS task/service events, PostgreSQL, CloudFront, WAF, VPC flow; ALB logs in S3; `ops/scripts/runtime/logs.sh` and saved Logs Insights queries |
| Deployable on a major cloud | AWS |
| Historical metrics to find and debug bottlenecks | CloudWatch metrics from structured logs (per-route p50/p95/p99), ECS service CPU/memory, RDS (+ Performance Insights), CloudFront/WAF, deploy and load-test history; one dashboard per environment; 18 alarms incl. anomaly detection |

Deliverables the task asks for:

| Deliverable | Where |
|---|---|
| Architecture diagram / PPT | `architecture/architecture.{svg,png}`, `pipeline.{svg,png}`, `architecture/Conduit-CD-architecture.pptx` |
| Configuration scripts | `infra/terraform` (bootstrap, platform envs, `service`), `ops/docker/Dockerfile` |
| Runtime handling scripts (start / stop / scale nodes) | `ops/scripts/runtime/{start,stop,scale,restart,rollback,status,logs,run-job}.sh` |
| Backup scripts | `ops/scripts/backup/` (`db-backup.sh`, `verify-backup.sh`, `db-restore.sh` run as Fargate tasks from the `tools` image, scheduled by EventBridge Scheduler; `rds-snapshot.sh`, `rds-pitr-restore.sh`, `backup-status.sh` run from a workstation) |
| CI/CD code | `.github/workflows/`, `ops/scripts/{ci,deploy}/` |

## Repository map

```
apps/                      the application (vendored RealWorld backend + frontend), CHANGES.md lists deviations
specs/                     RealWorld API (Hurl) and end-to-end (Playwright) suites, used as deployment tests
infra/terraform/           bootstrap/ (state, OIDC roles, ECR), envs/{staging,production}/ (platform stack),
                           service/ (per-release stack: task definitions, ECS service, schedules),
                           modules/{foundation,network,database,compute,edge,monitoring,backup,platform}
ops/docker/                Dockerfile (targets api and tools) and the API entrypoint
ops/scripts/ci/            build-images, package/upload frontend, run-ecs-task, wait-ecs-deployment, smoke test, migration guard
ops/scripts/deploy/        deploy.sh (rollout + auto-rollback), frontend-release.sh
ops/scripts/runtime/       status, scale, stop, start, restart, rollback, logs, run-job
ops/scripts/backup/        dump, restore, verify, migrate (inside the tools image); snapshot, PITR, status (workstation)
ops/tests/perf/            k6 script, regression gate, mock API and self-test
ops/db/roles.sql           least-privilege database role
.github/workflows/         ci, deploy, rollback, synthetic probe, CodeQL
architecture/              ARCHITECTURE.md, diagrams and deck; regenerate with build_diagrams.py
                           (python); build_deck.js needs pptxgenjs plus apply_theme.js from the
                           pptx skill (PPTX_SKILL_DIR), so the built .pptx is committed as-is
```

## How a change reaches production

1. A pull request runs lint, unit tests, builds, the **API container image against a real Postgres
   with the Hurl API suite** (read-only root filesystem, migrated by the tools image), migration and IaC checks, and a read-only Terraform plan.
2. Merge to `main` builds the `api` and `tools` images **once**, pushes them to ECR (immutable
   tags, scan on push) and deploys them by digest.
3. Staging: platform apply, migrate (ECS task), service apply (rolling ECS deployment), smoke test, API suite, browser tests, load test and
   regression gate.
4. Production (after a manual approval, and only when `ENABLE_PRODUCTION=true`): RDS snapshot,
   migrate (expand-only), ECS rolling deployment that never drops below full capacity, circuit
   breaker and alarm-triggered rollback, smoke test, frontend switch.

Quick start (details in the [runbook](RUNBOOK.md)): `tofu apply` the bootstrap stack, set the
GitHub repository variables, set `domain_name` for production, merge to `main`.

## Verification status (what was and was not proven)

**Executed and passing**

* OpenTofu `fmt`, `init` and `validate` on `bootstrap`, both environments and the `service`
  stack. A read-only `tofu plan` of the staging platform against the real AWS account (157
  resources, no errors) and of the bootstrap stack (30 resources, including the ECR repositories).
* Docker: both image targets build (linux/arm64 locally). End to end on a laptop: the `tools`
  image migrated PostgreSQL 16 and applied `roles.sql` with a password containing `@:/`; the `api`
  image ran with a read-only root filesystem as the least-privilege `conduit_app` role,
  `/health/ready` passed, a user registered, `x-app-version` matched, the ECS health-check
  command exited 0 and SIGTERM shut down cleanly. The tools image ships pg_dump 16, AWS CLI v2
  and jq, and runs as uid 10001.
* Frontend: production build with budgets and the Vitest suite. Backend: Nx build and
  TypeScript check.
* **The performance gate end to end**: `ops/tests/perf/selftest.sh` runs the real k6 script and the
  real comparator against a mock API: healthy runs pass, +80 ms on `/api/articles` fails and
  names the affected endpoints, and the regressed run stays out of the baseline.

**Not yet executed**

* `tofu apply`, a real ECS deployment, rollback, scheduled backup and restore in AWS.
* `shellcheck`, `actionlint` and `hadolint` after the Fargate change (CI runs them; locally:
  `brew install shellcheck actionlint hadolint`). The linux/amd64 image build (CI builds it).
* The disaster-recovery rebuild is documented but not rehearsed.

**Known trade-offs** (also in ARCHITECTURE.md, section 7): no IAM permission boundary on deploy
roles; the PR plan role can read Terraform state; Actions pinned by major version rather than SHA;
both environments in one AWS account (only staging is deployed); production needs a domain; the legacy lint findings of the
vendored backend are warnings (technical debt in `apps/CHANGES.md`).

## Pushing this repository

The task asks for the code in the Toptal git repository; CI/CD can run on GitHub provided the
same code is in both:

```bash
git remote add toptal <toptal-repo-url>     # the repository the task provided
git remote add origin <github-repo-url>     # where the workflows will run
git push toptal main && git push origin main
```

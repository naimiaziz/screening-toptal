# Conduit: scalable, secure continuous delivery on AWS

A production-style delivery platform for a full-stack web application. The application is the
[RealWorld](https://github.com/gothinkster/realworld) "Conduit" blog (Angular + Express/Prisma +
PostgreSQL); the work is everything around it: infrastructure as code, an immutable-container-image
deployment pipeline with automatic rollback, a performance-regression gate, centralised logs and
metrics, tested backups and a least-privilege security model.

![Architecture](architecture/architecture.png)

* **Interview deck:** `architecture/Conduit-CD-interview.pptx` (speaker notes included)
* **Design document:** [`architecture/ARCHITECTURE.md`](architecture/ARCHITECTURE.md)
* **Operations:** [`RUNBOOK.md`](RUNBOOK.md)
* **Pipeline diagram:** [`architecture/pipeline.png`](architecture/pipeline.png)
* Original RealWorld README: [`UPSTREAM_README.md`](UPSTREAM_README.md). Changes to the
  vendored apps: [`apps/CHANGES.md`](apps/CHANGES.md)

## Requirements and where they are met

| Requirement | Implementation |
|---|---|
| Architecture in tiers (application, database, ...) | Edge (CloudFront, WAF, S3), application (ALB + ECS Fargate service in private subnets), data (RDS in isolated subnets); three subnet tiers per AZ. Operations jobs run as one-off / scheduled Fargate tasks. [ARCHITECTURE.md, section 2](architecture/ARCHITECTURE.md) |
| Entire architecture provisioned with a tool | OpenTofu/Terraform: `infra/terraform/bootstrap` (once per account), six platform layers (`foundation`, `network`, `database`, `cluster`, `entrypoint`, `operations`) and a per-release `service` stack, each with its own state; one multi-stage Dockerfile (`ops/docker`) for the `api` and `tools` images |
| Deployment and test execution fully automated | Branch push: tests, build once, deploy to staging, staging tests (`ci.yml`). Merge to main reuses the build (`main.yml`); a `vX.Y.Z` tag makes it a version (`release.yml`); the *Deploy* workflow ships a version to an environment or rolls back. One script, `ops/scripts/deploy/deploy.sh`, does every rollout, with automatic rollback |
| Catch performance regressions (bonus) | k6 load test with absolute SLOs plus a relative gate against the rolling median of past runs (`ops/tests/perf`), a self-test that proves the gate catches an injected slowdown, Angular bundle budgets. The staging gate is built and currently switched off (`PERF_ENABLED`) |
| Database and mutable storage backed up at least daily | RDS PITR, AWS Backup daily + monthly, daily `pg_dump` to a versioned S3 bucket, **restore proof twice a week** (latest dump restored into a scratch database and checked). Cross-region copies optional (`enable_dr_copy`; off on this single-region account). All other storage is rebuilt from git |
| All relevant logs for all tiers, not only on hosts | CloudWatch Logs for CloudFront, WAF, API tasks, ECS events, ops jobs, PostgreSQL and VPC flow; ALB logs in S3. `ops/scripts/runtime/logs.sh` and 7 saved Logs Insights queries |
| Deployable on a major cloud | AWS (eu-north-1; CloudFront, WAF and ACM in us-east-1) |
| Historical metrics to find and debug bottlenecks | Per-route p50/p95/p99 from structured logs, ECS CPU/memory, Node.js event loop, RDS + Performance Insights, CloudFront/WAF, deploy and load-test history; one dashboard per environment (19 widgets); 17 alarms incl. anomaly detection |

Deliverables the task asks for:

| Deliverable | Where |
|---|---|
| Architecture diagram / PPT | `architecture/architecture.{svg,png}`, `pipeline.{svg,png}`, `architecture/Conduit-CD-interview.pptx` |
| Configuration scripts | `infra/terraform` (bootstrap, six layers, `service`; per-layer values in `<layer>/config/`), `ops/docker/Dockerfile` |
| Runtime handling scripts (start / stop / scale nodes) | `ops/scripts/runtime/{start,stop,scale,restart,rollback,status,logs,run-job,infra}.sh` |
| Backup scripts | `ops/scripts/backup/` (`db-backup.sh`, `verify-backup.sh`, `db-restore.sh` run as Fargate tasks from the `tools` image, scheduled by EventBridge Scheduler; `rds-snapshot.sh`, `rds-pitr-restore.sh`, `backup-status.sh` run from a workstation) |
| CI/CD code | `.github/workflows/`, `ops/scripts/{ci,deploy}/` |

## Repository map

```
apps/                      the application (vendored RealWorld backend + frontend), CHANGES.md lists deviations
specs/                     RealWorld API (Hurl) and end-to-end (Playwright) suites, used as deployment tests
infra/terraform/           bootstrap/   state bucket, artifact bucket, ECR, GitHub OIDC roles (local state)
                           foundation/ network/ database/ cluster/ entrypoint/ operations/
                                        the six platform layers, applied in that order
                           service/     per-release stack: task definitions, ECS service, autoscaling, schedules
                           <layer>/config/{common.yaml,staging.yml,prod.yml}   values per environment
                           modules/     foundation, network, database, backup, compute, edge, monitoring,
                                        env (config loader), upstream (reads lower layers' outputs)
ops/docker/                Dockerfile (targets api and tools) and the API entrypoint
ops/scripts/ci/            build/promote images, package/upload frontend, run-ecs-task, wait-ecs-deployment,
                           smoke test, migration guard, Terraform plan
ops/scripts/deploy/        deploy.sh (rollout + auto-rollback), frontend-release.sh
ops/scripts/runtime/       infra (plan/apply/destroy layers), status, scale, stop, start, restart, rollback,
                           logs, run-job
ops/scripts/backup/        dump, restore, verify, migrate (inside the tools image); snapshot, PITR, status (workstation)
ops/tests/perf/            k6 script, regression gate, mock API and self-test
ops/db/roles.sql           least-privilege database role
.github/workflows/         ci, main, release, deploy, infra, terraform (plans), staging-tests, synthetic,
                           codeql, dependency-report; reusable: deploy-env, infra-layer, release-artifacts
architecture/              ARCHITECTURE.md, diagrams (build_diagrams.py, needs rsvg-convert for PNGs) and the
                           deck (build_interview_deck.js, needs pptxgenjs; the built .pptx is committed)
```

## How a change reaches production

1. **Branch push** (`ci.yml`): lint, unit tests, builds with bundle budgets, IaC and shell linters,
   then **the release images against a real Postgres with the Hurl API suite** (migrated by the
   tools image, API running read-only as the least-privilege role). Changed Terraform layers are
   planned with a read-only role (`terraform.yml`).
2. **Publish**, same run: the `api` and `tools` images are built **once** (ARM64), pushed to ECR
   (immutable tags: commit sha and git tree hash), the SPA bundle and SBOM go to S3.
3. **Staging**, same run: `deploy.sh staging <sha>`: digests resolved, migration only when the
   schema changed, ECS rolling deployment (on Fargate Spot), frontend, smoke test; then the Hurl
   core flow (blocking), the full spec suite and Playwright (report-only).
4. **Merge to main** (`main.yml`): the branch build is found by git tree hash and re-tagged;
   nothing is rebuilt or deployed. **Tag `vX.Y.Z`** (`release.yml`): the same digests get the
   version tag, and a GitHub Release is created.
5. **Production**: *Actions > Deploy*, pick the tag and the environment (production needs
   `ENABLE_PRODUCTION=true` and passes the environment's reviewers): RDS snapshot, migration if
   needed (expand-only), rolling deployment that never drops below full capacity, circuit breaker
   and alarm rollback, frontend, smoke test. Ticking *rollback* puts the previous release back.

Infrastructure is changed separately: *Actions > Infrastructure* (or `ops/scripts/runtime/infra.sh`)
plans, applies or destroys the layers. Quick start in the [runbook](RUNBOOK.md).

## Verification status (what was and was not proven)

**Proven on AWS (staging, eu-north-1)**

* All six layers and the service stack applied; staging serves the site through CloudFront.
* The full pipeline end to end: branch push → tests → publish → staging deploy → staging tests;
  merge → main; tag `v1.1.0` → Release (first green run on 11 December 2026). The same flow
  also runs from a laptop with the same scripts.
* Migration skip when the schema is unchanged (fingerprint recorded in SSM); API tasks on
  Fargate Spot, one per AZ.
* Backup and restore proof: dump taken, restored into a scratch database and checked
  (235 users, 98 articles).
* Locally: the performance gate self-test (`ops/tests/perf/selftest.sh`): healthy runs pass,
  +80 ms on `/api/articles` fails and names the endpoints, the regressed run stays out of the baseline.

**Not yet done**

* Production is configured (`prod.yml` in each layer) but not deployed, to stay within the
  budget; it needs a domain (`domain_name`).
* The k6 gate on staging is switched off (`PERF_ENABLED`) while functional checks settle.
* The full RealWorld Hurl suite and Playwright run report-only: the vendored app predates parts of
  the spec (Playwright 90/124 passing).
* The disaster-recovery rebuild is documented but not rehearsed (single-region account).

**Known trade-offs** (also in ARCHITECTURE.md, section 7): no IAM permission boundary on deploy
roles; the PR plan role can read Terraform state; Actions pinned by major version rather than SHA;
both environments in one AWS account; the legacy lint findings of the vendored backend are
warnings (technical debt in `apps/CHANGES.md`).

## Pushing this repository

The task asks for the code in the Toptal git repository; CI/CD runs on GitHub, so the same code is
pushed to both:

```bash
git remote add toptal <toptal-repo-url>     # the repository the task provided
git push toptal main && git push origin main
```

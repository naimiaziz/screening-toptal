# Conduit: scalable, secure continuous delivery on AWS

A production-style delivery platform for a full-stack web application. The application is the
[RealWorld](https://github.com/gothinkster/realworld) "Conduit" blog (Angular + Express/Prisma +
PostgreSQL); the work is everything around it: infrastructure as code, an immutable-image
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
| Architecture in tiers (application, database, ...) | Edge (CloudFront, WAF, S3), application (ALB + Auto Scaling Group), data (RDS Multi-AZ in isolated subnets), operations node. [ARCHITECTURE.md, section 2](architecture/ARCHITECTURE.md) |
| Entire architecture provisioned with a tool | Terraform/OpenTofu (`infra/terraform`: bootstrap + 8 modules + 2 environments) for infrastructure; Packer + Ansible (`infra/packer`, `infra/ansible`) for the machine image |
| Deployment and test execution fully automated | `.github/workflows/ci.yml` (every PR), `deploy.yml` (every merge: build, bake, staging, tests, production), `rollback.yml`; one script, `ops/scripts/deploy/deploy.sh`, does the rollout for both |
| Catch performance regressions (bonus) | k6 load test with absolute SLOs plus a relative gate against the rolling median of past runs (`ops/tests/perf`), a self-test that proves the gate catches an injected slowdown, Angular bundle budgets |
| Database and mutable storage backed up at least daily | RDS PITR (35 d), AWS Backup daily + monthly, daily `pg_dump` to a versioned S3 bucket (cross-region copies optional with `enable_dr_copy`; off on this single-region account), **weekly automated restore proof**. All other storage is rebuilt from git |
| All relevant logs for all tiers, not only on hosts | CloudWatch Logs for app, OS, ops jobs, PostgreSQL, CloudFront, WAF, VPC flow; ALB logs in S3; `ops/scripts/runtime/logs.sh` and saved Logs Insights queries |
| Deployable on a major cloud | AWS |
| Historical metrics to find and debug bottlenecks | CloudWatch metrics from structured logs (per-route p50/p95/p99), host, RDS (+ Performance Insights), CloudFront/WAF, deploy and load-test history; one dashboard per environment; 18 alarms incl. anomaly detection |

Deliverables the task asks for:

| Deliverable | Where |
|---|---|
| Architecture diagram / PPT | `architecture/architecture.{svg,png}`, `pipeline.{svg,png}`, `architecture/Conduit-CD-architecture.pptx` |
| Configuration scripts | `infra/terraform`, `infra/ansible`, `infra/packer` |
| Runtime handling scripts (start / stop / scale nodes) | `ops/scripts/runtime/{start,stop,scale,restart,rollback,status,logs}.sh` |
| Backup scripts | `ops/scripts/backup/` (`db-backup.sh`, `verify-backup.sh`, `db-restore.sh` run on the ops node; `rds-snapshot.sh`, `rds-pitr-restore.sh`, `backup-status.sh` run from a workstation) |
| CI/CD code | `.github/workflows/`, `ops/scripts/{ci,deploy}/` |

## Repository map

```
apps/                      the application (vendored RealWorld backend + frontend), CHANGES.md lists deviations
specs/                     RealWorld API (Hurl) and end-to-end (Playwright) suites, used as deployment tests
infra/terraform/           bootstrap/, envs/{staging,production}/, modules/{foundation,network,database,compute,edge,monitoring,backup,platform}
infra/packer/              one AMI per commit
infra/ansible/             roles: base (hardening), nodejs, cloudwatch_agent, conduit_app, conduit_ops
ops/scripts/ci/            package, upload, migrate (SSM), smoke test, frontend deploy, refresh waiter, migration guard
ops/scripts/deploy/        deploy.sh (rollout + auto-rollback), frontend-release.sh
ops/scripts/runtime/       status, scale, stop, start, restart, rollback, logs
ops/scripts/backup/        dump, restore, verify (on the ops node); snapshot, PITR, status (workstation)
ops/tests/perf/            k6 script, regression gate, mock API and self-test
ops/db/roles.sql           least-privilege database role
.github/workflows/         ci, deploy, rollback, synthetic probe, CodeQL
architecture/              ARCHITECTURE.md, diagrams and deck; regenerate with build_diagrams.py
                           (python); build_deck.js needs pptxgenjs plus apply_theme.js from the
                           pptx skill (PPTX_SKILL_DIR), so the built .pptx is committed as-is
```

## How a change reaches production

1. A pull request runs lint, unit tests, builds, the **release tarball against a real Postgres
   with the Hurl API suite**, migration and IaC checks, and a read-only Terraform plan.
2. Merge to `main` builds the artifacts **once** and bakes an immutable AMI.
3. Staging: migrate, rolling replacement, smoke test, API suite, browser tests, load test and
   regression gate.
4. Production (after a manual approval): RDS snapshot, migrate (expand-only), rolling replacement
   that never drops below full capacity, alarm-triggered rollback, smoke test, frontend switch.

Quick start (details in the [runbook](RUNBOOK.md)): `tofu apply` the bootstrap stack, set the
GitHub repository variables, set `domain_name` for production, merge to `main`.

## Verification status (what was and was not proven)

This repository was developed without access to an AWS account, so I want to be precise about
what has been executed.

**Executed and passing**

* OpenTofu `fmt`, `init` and `validate` on `bootstrap` and both environments (real AWS provider
  schema); `tflint` with zero findings. The production domain requirement was exercised and
  produces its error message.
* `ansible-lint` (production profile), `yamllint` and `ansible-playbook --syntax-check`;
  `shellcheck` on every shell script; `actionlint` on every workflow; the Packer template parsed
  as HCL.
* Backend: Nx build and TypeScript check, lint (0 errors), 4 of 5 Jest suites (the fifth needs
  `prisma generate`, which CI runs). Frontend: production build with budgets, **180 of 180**
  Vitest tests.
* **The performance gate end to end**: `ops/tests/perf/selftest.sh` runs the real k6 script and the
  real comparator against a mock API: healthy runs pass, +80 ms on `/api/articles` fails and
  names the affected endpoints, and the regressed run stays out of the baseline.

**Not executed here (needs a real account or network access I did not have)**

* `tofu plan` / `apply`, the Packer bake, and an actual deployment, rollback or restore.
  The first real run will probably surface small issues (IAM actions, provider behaviours);
  the scripts are written to be idempotent so fixing and re-running is cheap.
* The backend was never started against PostgreSQL in my sandbox (the Prisma engine download is
  blocked there), so the Hurl and Playwright suites, and the `api-integration` CI job, have not
  been run. The job is built to catch exactly that on the first pull request.
* `.terraform.lock.hcl` files are not committed; run `tofu init` once per root and commit them.
* The disaster-recovery rebuild is documented but not rehearsed.

**Known trade-offs** (also in ARCHITECTURE.md, section 7): no IAM permission boundary on deploy
roles; the PR plan role can read Terraform state; Actions pinned by major version rather than SHA;
both environments in one AWS account; production needs a domain; the legacy lint findings of the
vendored backend are warnings (technical debt in `apps/CHANGES.md`).

## Pushing this repository

The task asks for the code in the Toptal git repository; CI/CD can run on GitHub provided the
same code is in both:

```bash
git remote add toptal <toptal-repo-url>     # the repository the task provided
git remote add origin <github-repo-url>     # where the workflows will run
git push toptal main && git push origin main
```

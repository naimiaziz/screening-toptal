# Runbook

Commands are run from the repository root with AWS credentials for the right account
(`aws login`, `aws sso login` or a role assumed through your identity provider). `<env>` is
`staging` or `production`. Region defaults to `eu-north-1` (`AWS_REGION` overrides; see
"Changing region" in 1.3).

Required tools: AWS CLI v2, OpenTofu >= 1.9 (or Terraform), `jq`, `curl`; Docker (with buildx)
and Node.js only if you build releases by hand (the pipeline does it).

---

## 1. One-time setup

### 1.1 Bootstrap the AWS account

```bash
cd infra/terraform/bootstrap
tofu init
tofu apply -var github_repo=<owner>/<repo> -var region=<region>   # add -var create_oidc_provider=false if the account has one
tofu output
```

Creates: the Terraform state bucket, the release/artifact bucket (frontend builds, SBOMs, perf
baselines), the ECR repositories `conduit/api` and `conduit/tools` (immutable tags, scanned on
push), the GitHub OIDC provider and the four pipeline roles (`plan`, `build`, `staging`,
`production`).

The bootstrap stack keeps its own state locally (`terraform.tfstate`, git-ignored) because it
creates the bucket the other stacks use. Back that file up, or migrate it into the new state
bucket (`tofu init -migrate-state` after adding an `s3` backend block).

### 1.2 Configure the environments

1. `infra/terraform/envs/<env>/terraform.tfvars`: set `alert_email`.
2. Sizing lives in `infra/terraform/envs/<env>/main.tf` (`api_cpu`, `api_memory`, `api_min_tasks`,
   `api_max_tasks`, database class, retention).
3. **Production requires a domain**: set `domain_name` and `route53_zone_id` (a hosted zone you own).
   Terraform refuses to plan without them, because the CloudFront-to-ALB hop must be TLS.
   Staging works without a domain (it uses the CloudFront hostname).
4. Commit.

### 1.3 Configure GitHub

Repository **variables** (Settings, Secrets and variables, Actions, Variables):

| Variable | Value |
|---|---|
| `AWS_REGION` | the region the bootstrap was applied in (optional; default `eu-north-1`) |
| `AWS_DR_REGION` | optional second region for backup copies; only used with `enable_dr_copy = true` |
| `AWS_ROLE_PLAN` / `AWS_ROLE_BUILD` / `AWS_ROLE_STAGING` / `AWS_ROLE_PRODUCTION` | `role_arns` output of the bootstrap |
| `ENABLE_PRODUCTION` | `true` to deploy and plan production; unset = staging only |
| `IMAGE_PLATFORM` | optional, `linux/amd64` (default) or `linux/arm64`; must match `cpu_architecture` |
| `PRODUCTION_URL` | public URL, enables the 15-minute synthetic probe |
| `PERF_DURATION`, `PERF_BROWSE_RPS`, `PERF_WRITE_RPS`, `PERF_SLO_SCALE` | optional load-test tuning |

No secrets are needed: AWS access is keyless (OIDC).

**Environments** (Settings, Environments): create `staging` and `production`; on `production`
add **required reviewers** (this is the manual approval gate) and restrict deployment to the
`main` branch.

**Changing region.** The region is one setting: the `AWS_REGION` variable. The workflows and
`deploy.sh` pass it to Terraform as `-var region=...` and as the state-backend region, and the
images are pushed to ECR there. The bootstrap must be applied in the same region (its state
bucket, ECR repositories and the regions the deploy roles may use are scoped to it), so a move
to another region means: re-apply the bootstrap with `-var region=<new>`, update `AWS_REGION`,
and update `region` in `envs/*/terraform.tfvars` and `backend.hcl` for manual runs. CloudFront,
its certificate, WAF and CloudFront logs always live in `us-east-1`, whatever the primary region is.

**Single-region accounts.** Some accounts (for example AWS Free plan accounts) can only use
regional services in their home region. Keep `enable_dr_copy = false` (the current setting):
backups then stay in the primary region (RDS point-in-time recovery, AWS Backup daily and
monthly, versioned `pg_dump` bucket, weekly restore test), and no second-region resources are
created. To copy backups to a second region, set `enable_dr_copy = true` and `dr_region` (or
`AWS_DR_REGION`), and re-apply the bootstrap with `-var dr_region=<region>` so the deploy roles
may use it.

**Branch protection** on `main`: require the `CI` workflow's jobs, require reviews, no force push.

### 1.4 First deployment of an environment

Merge to `main` (or run the *Deploy* workflow with `target: staging`). `deploy.sh` notices that
the API service does not exist yet and runs the first-deployment sequence automatically:

1. apply the platform stack (network, database, ALB, ECS cluster, monitoring, backups),
2. register the task definitions **without** the API service, run the migration task (creates
   the schema and the least-privilege database role),
3. create the API service, wait for it to be healthy behind the ALB,
4. smoke test, then (pipeline) Hurl, Playwright, k6.

By hand, the whole release flow from a laptop:

```bash
export AWS_REGION=eu-north-1 SHA=$(git rev-parse HEAD)
ops/scripts/ci/build-images.sh "$SHA" --push          # api + tools images -> ECR
ops/scripts/ci/package-release.sh "$SHA"              # frontend build
ops/scripts/ci/upload-release.sh "$SHA"               # frontend -> artifact bucket
ops/scripts/deploy/deploy.sh staging "$SHA"           # platform, migrate, roll out, smoke
ops/scripts/deploy/frontend-release.sh staging "$SHA" # SPA -> S3 + CloudFront invalidation
```

If a first deployment is interrupted, run it again; every step is idempotent.

---

## 2. Everyday operations

### Deploy

Merge to `main`. Watch the *Deploy* workflow; approve the production job when staging and the
performance gate are green (production runs only with `ENABLE_PRODUCTION=true`).

By hand (identical to what the pipeline runs): `ops/scripts/deploy/deploy.sh <env> <sha>`
(add `--plan-only` first to see what both Terraform stacks would change, `--skip-platform` to
release without touching infrastructure).
Exit codes: `0` live, `1` failed and automatically rolled back, `3` failed **and** the rollback
failed (page a human: section 4).

### Roll back

* GitHub: *Actions, Rollback, Run workflow* (environment, optional sha). Rolls backend **and**
  frontend back to the previous release.
* CLI: `ops/scripts/runtime/rollback.sh <env> [sha]` then
  `ops/scripts/deploy/frontend-release.sh <env> <sha>`.

Any release whose images are still in ECR can be the target (the 50 most recent are kept).
The database is not rolled back: migrations are expand-only, so old code runs on the new schema.

### Status

```bash
ops/scripts/runtime/status.sh <env>     # release, ECS service and deployments, tasks, targets, database, backups, alarms
```

### Scale

```bash
ops/scripts/runtime/scale.sh production 8                 # set desired tasks within min..max
ops/scripts/runtime/scale.sh production 14 --max 20 --yes # raise the ceiling first (runtime override)
```

Application Auto Scaling handles normal load (CPU and requests per task). A `--min/--max`
change lasts until the next deploy; make it permanent in `envs/<env>/main.tf`.

### Stop and start (save money on staging)

```bash
ops/scripts/runtime/stop.sh staging --stop-db     # API to zero tasks, schedules paused, database stopped (single-AZ only)
ops/scripts/runtime/start.sh staging              # database up, schedules on, capacity restored, waits for health
```

What still costs money while stopped: NAT gateway, load balancer, WAF, CloudWatch. To pay
nothing, destroy the environment (section 7) and redeploy later; it comes back from code.
Production is protected: it needs `ALLOW_PRODUCTION_STOP=yes` **and** `--yes`.

### Restart without a release (rotate a secret, recycle tasks)

```bash
ops/scripts/runtime/restart.sh <env>              # rolling replacement of every task, zero downtime
```

### Run a job now

```bash
ops/scripts/runtime/run-job.sh <env> backup          # pg_dump -> S3 now
ops/scripts/runtime/run-job.sh <env> verify          # restore test of the latest dump
ops/scripts/runtime/run-job.sh <env> migrate-status  # applied / pending migrations
```

Each job is a one-off ECS task from the running release's tools image; its output is printed and
kept in the `ops` log group.

### Shell in a running task (rarely needed)

```bash
aws ecs execute-command --cluster conduit-<env> --task <task-id> --container api --interactive --command sh
```

Needs `enable_exec = true` for the environment (staging has it) and the Session Manager plugin;
every session is audited through SSM. There is no SSH anywhere.

---

## 3. Looking at the system

```bash
ops/scripts/runtime/logs.sh <env> app --errors --since 30m --follow   # API errors, all tasks
ops/scripts/runtime/logs.sh <env> app --slow --since 2h               # slow SQL
ops/scripts/runtime/logs.sh <env> ecs --since 2h                      # why a task stopped, deployments
ops/scripts/runtime/logs.sh <env> db|ops|cloudfront|waf|flow --since 1h
ops/scripts/runtime/logs.sh <env> insights 'stats count(*) as n by route | sort n desc | limit 10' --since 1h
```

The dashboard is the `dashboard_url` Terraform output (`tofu -chdir=infra/terraform/envs/<env> output`).
Saved Logs Insights queries are under CloudWatch, Logs Insights, Queries, folder `conduit-<env>`.
RDS Performance Insights (RDS console) shows the top SQL by load.

---

## 4. Incidents

Alarms go to the SNS topic (email set in `alert_email`). First move for anything user-facing:
`status.sh <env>` and the dashboard.

| Symptom / alarm | Likely cause | Do |
|---|---|---|
| `deploy-guard-*` fired during a rollout | the new release raised 5xx or p99 | Nothing: ECS is rolling back by itself and `deploy.sh` re-applies the previous release. Then read `logs.sh <env> app --errors`; fix forward in a new commit. |
| `deploy.sh` exited 3 | rollout failed and rollback did not complete | `status.sh` (deployments, events); `logs.sh <env> ecs`; re-run `rollback.sh <env>`. |
| `unhealthy-hosts` / `healthy-tasks-below-minimum` | bad task, bad release, dependency down | `logs.sh <env> ecs` (stopped reasons), `logs.sh <env> app`; ECS replaces failed tasks; `restart.sh` if a fleet-wide state is suspect. |
| `api-latency-anomaly`, p99 high | database, saturation, a slow query | Dashboard: slow routes and RDS widgets; `logs.sh <env> app --slow`; RDS Performance Insights; `scale.sh` out if CPU-bound. |
| `api-cpu-high`, `api-memory-high` | load above what autoscaling allows, or a leak | `status.sh`; raise `--max` with `scale.sh`; bigger `api_cpu`/`api_memory` in code. |
| `rds-cpu-high`, `rds-connections-high` | expensive query or too many connections | Performance Insights for the top SQL; check recent migration; scale the instance class; RDS Proxy long term. |
| `rds-free-storage-low` | growth faster than autoscaling | Raise `db_max_allocated_storage_gb`; find the biggest tables. |
| `daily-dump-missed` | backup task failing or schedule paused | `logs.sh <env> ops --since 24h`; check the `conduit-<env>-backup` schedule is ENABLED; `run-job.sh <env> backup`. |
| `restore-verification-missed` | the weekly restore test failed or did not run | `logs.sh <env> ops`; `run-job.sh <env> verify`; treat as "backups unproven" until it succeeds. |
| Site down but API healthy (or the reverse) | CloudFront/WAF/S3 issue | `logs.sh <env> waf` and `cloudfront`; WAF may be blocking: look for `COUNT`/`BLOCK` actions. |
| Synthetic probe workflow failing | outage visible from outside | `status.sh`; CloudFront and DNS first. |
| Suspected credential leak | | Rotate: JWT secret (new secret version, then `restart.sh`), DB password (Secrets Manager rotation, then `restart.sh`), then review CloudTrail. |

---

## 5. Backups and recovery

```bash
ops/scripts/backup/backup-status.sh <env>        # newest backup per layer; non-zero exit when stale
ops/scripts/backup/rds-snapshot.sh <env> <label> # manual snapshot (kept until deleted)
```

### Restore the database: logical dump (data corruption, bad migration)

1. Stop writes: `ops/scripts/runtime/stop.sh <env>` (keeps the database running).
2. `ops/scripts/runtime/run-job.sh <env> restore --from latest` restores into a **new** database,
   `conduit_restored`, and leaves the live one untouched. Inspect it.
3. `ops/scripts/runtime/run-job.sh <env> restore --from latest --swap` renames `conduit` to
   `conduit_old_<timestamp>` and the restored copy to `conduit` (reversible by renaming back).
4. `ops/scripts/runtime/start.sh <env>`, then `status.sh`.

### Restore the database: point in time (to any second of the retention window)

```bash
ops/scripts/backup/rds-pitr-restore.sh <env> --time 2026-12-08T09:41:00Z
```

Creates a **new** RDS instance (same subnet group, security groups, parameters, KMS key).
Verify it, then repoint the application (Terraform `db` identifier, or `run-job.sh <env> restore`
from a dump of that instance) as above. The damaged instance is kept for forensics until you
delete it.

### Disaster recovery drill (region lost; practise quarterly)

> **Requires `enable_dr_copy = true`.** With the current single-region setting there is no copy
> outside the primary region, so this drill does not apply; the regional-loss risk is accepted
> (see `architecture/ARCHITECTURE.md`, section 6).
>
> **Status: a documented procedure, not an automated or yet-rehearsed one.** With copies on, the
> data is protected cross-region (AWS Backup copy, replicated dump bucket) but the *rebuild* is manual.
> Known prerequisites that are not automated: the images must exist in the DR region (ECR
> replication, or push them there), and the Terraform state and artifact buckets live in the
> primary region, so a regional loss means bootstrapping and applying with a fresh state in the DR
> region. Expect the first drill to find more; fix them and update this section.

`<dr-region>` is the value of `dr_region` / `AWS_DR_REGION`, which holds the replicated dump
bucket and a copy of the AWS Backup recovery points.

1. Bootstrap `<dr-region>` and push the release's images there (`AWS_REGION=<dr-region> build-images.sh <sha> --push`).
2. `AWS_REGION=<dr-region> deploy.sh production <sha>`: VPC, empty RDS, migration, API.
3. Restore the newest dump from the DR bucket (`run-job.sh production restore --from s3://<dr-bucket>/<key> --swap`),
   or restore the AWS Backup recovery point into the new instance.
4. Publish the frontend, switch DNS.
5. Record the elapsed time (RTO) and the age of the restored data (RPO) and compare with
   `architecture/ARCHITECTURE.md`.

---

## 6. Changing things safely

* **Infrastructure**: change Terraform, open a PR, read the posted plans (platform and service),
  merge; deployment applies them. Never change an environment by hand in the console (the next
  apply would revert it, and CI shows the drift in its PR plan).
* **Database schema**: expand in one release, contract in the next. A breaking migration needs
  `[destructive-migration-ok]` in a commit message and a reason.
* **Base image / OS packages**: edit `ops/docker/Dockerfile`; the next release builds and rolls
  it out like any code change.
* **Dependencies**: Dependabot PRs go through the same pipeline.

## 7. Tear down

```bash
# 1. the service stack (API service, task definitions, schedules)
tofu -chdir=infra/terraform/service destroy -var-file=staging.tfvars -var region=$AWS_REGION \
  -var state_bucket=conduit-tfstate-<account-id> -var release_sha=x \
  -var api_image="$(aws ssm get-parameter --name /conduit/staging/release/api-image --query Parameter.Value --output text)" \
  -var tools_image="$(aws ssm get-parameter --name /conduit/staging/release/tools-image --query Parameter.Value --output text)"
# 2. the platform (staging; production has deletion protection and a vault lock by design)
tofu -chdir=infra/terraform/envs/staging destroy -var region=$AWS_REGION
# 3. bootstrap last, after emptying the state and artifact buckets and the ECR repositories
```

Both stacks must already be initialised against the S3 backend (`deploy.sh` does that).

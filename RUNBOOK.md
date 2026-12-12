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
push; lifecycle: every `v*` image is kept, untagged images expire after a day, the newest
`ecr_keep_images` (20) other builds are kept), the GitHub OIDC provider and the four pipeline
roles (`plan`, `build`, `staging`, `production`), trusted only for this repository.

The bootstrap stack keeps its own state locally (`terraform.tfstate`, git-ignored) because it
creates the bucket the other stacks use. Back that file up, or migrate it into the new state
bucket (`tofu init -migrate-state` after adding an `s3` backend block).

### 1.2 Configure the environments

Every layer reads its values from its own `config/` folder; the environment comes from the
OpenTofu workspace (`staging` → `staging.yml`, `production` → `prod.yml`, both merged over
`common.yaml`):

| What | Where |
|---|---|
| Alert email, log retention, domain | `infra/terraform/foundation/config/` |
| VPC CIDR, AZ count, NAT, VPC interface endpoints | `infra/terraform/network/config/` |
| DB class, Multi-AZ, storage, backup retention, vault lock | `infra/terraform/database/config/` |
| Task size, min/max tasks, Fargate Spot, CPU architecture, ECS Exec | `infra/terraform/cluster/config/` |
| CloudFront price class, WAF rate limits | `infra/terraform/entrypoint/config/` |
| Alarm thresholds (DB connections, DB memory) | `infra/terraform/operations/config/` |
| Backup and restore-proof schedules | `infra/terraform/service/config/` |

**Production requires a domain**: set `domain_name` and `route53_zone_id` (a hosted zone you
own). Terraform refuses to plan without them, because the CloudFront-to-ALB hop must be TLS.
Staging works without a domain (it uses the CloudFront hostname).

### 1.3 Configure GitHub

Repository **variables** (Settings, Secrets and variables, Actions, Variables):

| Variable | Value |
|---|---|
| `AWS_REGION` | the region the bootstrap was applied in (optional; default `eu-north-1`) |
| `AWS_DR_REGION` | optional second region for backup copies; only used with `enable_dr_copy: true` |
| `AWS_ROLE_PLAN` / `AWS_ROLE_BUILD` / `AWS_ROLE_STAGING` / `AWS_ROLE_PRODUCTION` | `role_arns` output of the bootstrap |
| `ENABLE_PRODUCTION` | `true` to allow deploying production; unset = staging only |
| `IMAGE_PLATFORM` | optional, `linux/arm64` (default) or `linux/amd64`; must match `cpu_architecture` |
| `PERF_ENABLED` | `true` turns on the k6 load test + regression gate on staging (off today) |
| `PERF_DURATION`, `PERF_BROWSE_RPS`, `PERF_WRITE_RPS`, `PERF_SLO_SCALE` | optional load-test tuning |
| `PRODUCTION_URL` | public URL, enables the 15-minute synthetic probe |

No secrets are needed: AWS access is keyless (OIDC).

**Environments** (Settings, Environments): create `staging` and `production`; on `production`
add **required reviewers** (the manual approval gate).

**Changing region.** The region is one setting: the `AWS_REGION` variable. The workflows and
the scripts pass it to OpenTofu and use it for ECR. The bootstrap must be applied in the same
region (its state bucket, ECR repositories and the regions the deploy roles may use are scoped
to it), so a move means: re-apply the bootstrap with `-var region=<new>` and update
`AWS_REGION`. CloudFront, its certificate, WAF and the WAF logs always live in `us-east-1`.

**Single-region accounts.** Some accounts (for example AWS Free plan accounts) can only use
regional services in their home region. Keep `enable_dr_copy: false` in
`database/config/common.yaml` (the current setting): backups then stay in the primary region.
To copy backups to a second region, set `enable_dr_copy: true` and `dr_region`, and re-apply
the bootstrap with `-var dr_region=<region>` so the deploy roles may use it.

### 1.4 First deployment of an environment

1. **Infrastructure**: *Actions > Infrastructure* with `apply` and layer `all` (optionally a
   `release` sha to deploy right after), or from a laptop:

   ```bash
   ops/scripts/runtime/infra.sh staging plan
   ops/scripts/runtime/infra.sh staging apply          # foundation → network → database → cluster → entrypoint → operations
   ```

2. **Application**: push a branch (CI deploys it to staging), or deploy a release by hand.
   `deploy.sh` notices that the API service does not exist yet: it registers the task
   definitions, runs the migration task (schema + least-privilege role), creates the service and
   waits for it to be healthy, then publishes the frontend and runs the smoke test.

The whole release flow from a laptop (what CI does):

```bash
export AWS_REGION=eu-north-1 SHA=$(git rev-parse HEAD)
ops/scripts/ci/build-images.sh "$SHA" --push          # api + tools images -> ECR
ops/scripts/ci/package-release.sh "$SHA"              # frontend build
ops/scripts/ci/upload-release.sh "$SHA"               # frontend -> artifact bucket
ops/scripts/deploy/deploy.sh staging "$SHA"           # migrate if needed, roll out, frontend, smoke test
```

If a first deployment is interrupted, run it again; every step is idempotent.

---

## 2. Everyday operations

### Deploy

* **Staging**: push a branch. CI tests it, builds it once, deploys it and runs the staging tests.
* **A version**: merge to `main`, then `git tag vX.Y.Z && git push origin vX.Y.Z` (the *Release*
  workflow tags the same images). Then *Actions > Deploy*, "Use workflow from" = the tag, choose
  the environment. Production needs `ENABLE_PRODUCTION=true` and the environment's reviewers.
* **By hand** (identical to what the pipeline runs): `ops/scripts/deploy/deploy.sh <env> <sha>`.
  Options: `--plan-only` (show the service-stack plan), `--force-migrate`, `--skip-migrate`,
  `--skip-snapshot`, `--no-auto-rollback`.

Exit codes: `0` live, `1` failed and automatically rolled back, `3` failed **and** the rollback
did not complete (section 4).

### Roll back

* GitHub: *Actions > Deploy* with **rollback** ticked (any ref): the previous release, API and
  frontend, no migration. Ticking it again flips back. For an older version, deploy its tag.
* CLI: `ops/scripts/runtime/rollback.sh <env> [sha]` (frontend included).

Any release whose images are still in ECR can be the target (every `v*` version, plus the 20
newest builds). The database is not rolled back: migrations are expand-only, so old code runs on
the new schema.

### Change infrastructure

*Actions > Infrastructure* (`plan`, `apply` or `destroy`, one layer or `all`), or
`ops/scripts/runtime/infra.sh <env> <plan|apply|destroy> [--layer <name>]`. A push that changes
`infra/terraform/**` plans the changed layers automatically (`terraform.yml`, read-only).
Bootstrap is applied by hand (`cd infra/terraform/bootstrap && tofu plan && tofu apply`).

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
change lasts until the next deploy; make it permanent in `infra/terraform/cluster/config/`.

### Stop and start (save money on staging)

```bash
ops/scripts/runtime/stop.sh staging --stop-db     # API to zero tasks, schedules paused, database stopped (single-AZ only)
ops/scripts/runtime/start.sh staging              # database up, schedules on, capacity restored, waits for health
```

What still costs money while stopped: NAT gateway, load balancer, WAF, CloudWatch. To pay
nothing, destroy the environment (section 7) and redeploy later; it comes back from code (the
images stay in ECR). AWS restarts a stopped database after 7 days. Production is protected: it
needs `ALLOW_PRODUCTION_STOP=yes` **and** `--yes`.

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

Needs `enable_exec: true` for the environment (staging has it) and the Session Manager plugin;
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

The dashboard is the `dashboard_url` output of the operations layer
(`tofu -chdir=infra/terraform/operations output dashboard_url`, workspace `<env>`). Saved Logs
Insights queries are under CloudWatch, Logs Insights, Queries, folder `conduit-<env>`. The WAF
log group is in `us-east-1`; ALB access logs are files in S3. RDS Performance Insights (RDS
console) shows the top SQL by load.

---

## 4. Incidents

Alarms go to the SNS topic (email set in `foundation/config`). First move for anything
user-facing: `status.sh <env>` and the dashboard.

| Symptom / alarm | Likely cause | Do |
|---|---|---|
| `deploy-guard-*` fired during a rollout | the new release raised 5xx or p99 | Nothing: ECS is rolling back by itself and `deploy.sh` re-applies the previous release. Then read `logs.sh <env> app --errors`; fix forward in a new commit. |
| `deploy.sh` exited 3 | rollout failed and rollback did not complete | `status.sh` (deployments, events); `logs.sh <env> ecs`; re-run `rollback.sh <env>`. A concurrent deploy (CI and a laptop at once) can also cause it: check the service is stable before acting. |
| `unhealthy-hosts` / `healthy-tasks-below-minimum` | bad task, bad release, dependency down, Spot reclaim | `logs.sh <env> ecs` (stopped reasons), `logs.sh <env> app`; ECS replaces failed tasks; `restart.sh` if a fleet-wide state is suspect. |
| `api-latency-anomaly`, p99 high | database, saturation, a slow query | Dashboard: slow routes and RDS widgets; `logs.sh <env> app --slow`; RDS Performance Insights; `scale.sh` out if CPU-bound. |
| `api-cpu-high`, `api-memory-high` | load above what autoscaling allows, or a leak | `status.sh`; raise `--max` with `scale.sh`; bigger `api_cpu`/`api_memory` in `cluster/config`. |
| `rds-cpu-high`, `rds-connections-high`, `rds-freeable-memory-low` | expensive query, too many connections, instance too small | Performance Insights for the top SQL; check recent migration; scale the instance class; RDS Proxy long term. |
| `rds-free-storage-low` | growth faster than autoscaling | Raise `db_max_allocated_storage_gb`; find the biggest tables. |
| `daily-dump-missed` | backup task failing or schedule paused | `logs.sh <env> ops --since 24h`; check the `conduit-<env>-backup` schedule is ENABLED (`stop.sh` pauses it); `run-job.sh <env> backup`. |
| `restore-verification-missed` | the restore proof failed or did not run | `logs.sh <env> ops`; `run-job.sh <env> verify`; treat as "backups unproven" until it succeeds. |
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
Verify it, then repoint the application (database layer identifier, or `run-job.sh <env> restore`
from a dump of that instance) as above. The damaged instance is kept for forensics until you
delete it. Retention: 1 day in staging, 35 days in production.

### Disaster recovery drill (region lost; practise quarterly)

> **Requires `enable_dr_copy: true`.** With the current single-region setting there is no copy
> outside the primary region, so this drill does not apply; the regional-loss risk is accepted
> (see `architecture/ARCHITECTURE.md`, section 6).
>
> **Status: a documented procedure, not an automated or yet-rehearsed one.** Known prerequisites
> that are not automated: the images must exist in the DR region (ECR replication, or push them
> there), and the Terraform state and artifact buckets live in the primary region, so a regional
> loss means bootstrapping and applying with a fresh state in the DR region.

1. Bootstrap `<dr-region>` and push the release's images there (`AWS_REGION=<dr-region> build-images.sh <sha> --push`).
2. `AWS_REGION=<dr-region> infra.sh production apply`, then `deploy.sh production <sha>`.
3. Restore the newest dump from the DR bucket (`run-job.sh production restore --from s3://<dr-bucket>/<key> --swap`),
   or restore the AWS Backup recovery point into the new instance.
4. Switch DNS.
5. Record the elapsed time (RTO) and the age of the restored data (RPO) and compare with
   `architecture/ARCHITECTURE.md`.

---

## 6. Changing things safely

* **Infrastructure**: change the layer's code or `config/`, push a branch and read the plan of the
  changed layers, merge, then apply with *Actions > Infrastructure*. Never change an environment
  by hand in the console (the next apply reverts it, and the plan shows the drift).
* **Database schema**: expand in one release, contract in the next. A breaking migration needs
  `[destructive-migration-ok]` in a commit message and a reason.
* **Base image / OS packages**: edit `ops/docker/Dockerfile`; the next release builds and rolls
  it out like any code change.
* **Dependencies**: Dependabot PRs go through the same pipeline.

## 7. Tear down

```bash
ops/scripts/runtime/infra.sh staging destroy        # service stack, then the six layers in reverse order
```

Or *Actions > Infrastructure* with `destroy` (type the environment name to confirm). The bootstrap
(state bucket, ECR, roles) is kept, so a later `infra.sh <env> apply` + `deploy.sh` brings the
environment back. Production is refused unless `ALLOW_PRODUCTION_DESTROY=yes`, and its deletion
protection must be lifted in `database/config/prod.yml` first. Remove the bootstrap last, after
emptying the state and artifact buckets and the ECR repositories.

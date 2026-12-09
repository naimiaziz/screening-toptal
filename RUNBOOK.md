# Runbook

Commands are run from the repository root with AWS credentials for the right account
(`aws sso login` or a role assumed through your identity provider). `<env>` is `staging` or
`production`. Region defaults to `eu-north-1` (`AWS_REGION` overrides; see "Changing region" in 1.3).

Required tools: AWS CLI v2, OpenTofu >= 1.9 (or Terraform), `jq`, `curl`; Packer and Ansible only
if you bake images by hand (the pipeline does it).

---

## 1. One-time setup

### 1.1 Bootstrap the AWS account

```bash
cd infra/terraform/bootstrap
tofu init
tofu apply -var github_repo=<owner>/<repo> -var region=<region>   # add -var create_oidc_provider=false if the account has one
tofu output
```

Creates: the Terraform state bucket, the release/artifact bucket, the network Packer builds in,
the GitHub OIDC provider and the four pipeline roles (`plan`, `build`, `staging`, `production`).

The bootstrap stack keeps its own state locally (`terraform.tfstate`, git-ignored) because it
creates the bucket the other stacks use. Back that file up, or migrate it into the new state
bucket (`tofu init -migrate-state` after adding an `s3` backend block).

### 1.2 Configure the environments

1. `infra/terraform/envs/<env>/terraform.tfvars`: set `artifacts_bucket` to the
   `artifacts_bucket` output (the placeholder is `conduit-artifacts-REPLACE_WITH_ACCOUNT_ID`) and
   `alert_email`.
2. **Production requires a domain**: set `domain_name` and `route53_zone_id` (a hosted zone you own).
   Terraform refuses to plan without them, because the CloudFront-to-ALB hop must be TLS.
   Staging works without a domain (it uses the CloudFront hostname).
3. Commit.

### 1.3 Configure GitHub

Repository **variables** (Settings, Secrets and variables, Actions, Variables):

| Variable | Value |
|---|---|
| `AWS_REGION` | the region the bootstrap was applied in (optional; default `eu-north-1`) |
| `AWS_DR_REGION` | optional second region for backup copies; only used with `enable_dr_copy = true` |
| `AWS_ROLE_PLAN` / `AWS_ROLE_BUILD` / `AWS_ROLE_STAGING` / `AWS_ROLE_PRODUCTION` | `role_arns` output of the bootstrap |
| `PACKER_SUBNET_ID` | `packer_subnet_id` output of the bootstrap |
| `PRODUCTION_URL` | public URL, enables the 15-minute synthetic probe |
| `PERF_DURATION`, `PERF_BROWSE_RPS`, `PERF_WRITE_RPS`, `PERF_SLO_SCALE` | optional load-test tuning |

No secrets are needed: AWS access is keyless (OIDC).

**Environments** (Settings, Environments): create `staging` and `production`; on `production`
add **required reviewers** (this is the manual approval gate) and restrict deployment to the
`main` branch.

**Changing region.** The region is one setting: the `AWS_REGION` variable. The workflows and
`deploy.sh` pass it to Terraform as `-var region=...` and as the state-backend region, and
Packer bakes the AMI there. The bootstrap must be applied in the same region (its state bucket
and the regions the deploy roles may use are scoped to it), so a move to another region means:
re-apply the bootstrap with `-var region=<new>`, update `AWS_REGION`, and update `region` in
`envs/*/terraform.tfvars` and `backend.hcl` for manual runs. CloudFront, its certificate, WAF and
CloudFront logs always live in `us-east-1`, whatever the primary region is.

**Single-region accounts.** Some accounts (for example AWS Free plan accounts) can only use
regional services in their home region. Keep `enable_dr_copy = false` (the current setting):
backups then stay in the primary region (RDS point-in-time recovery, AWS Backup daily and
monthly, versioned `pg_dump` bucket, weekly restore test), and no second-region resources are
created. To copy backups to a second region, set `enable_dr_copy = true` and `dr_region` (or
`AWS_DR_REGION`), and re-apply the bootstrap with `-var dr_region=<region>` so the deploy roles
may use it.

**Branch protection** on `main`: require the `CI` workflow's jobs, require reviews, no force push.

### 1.4 First deployment of an environment

Merge to `main` (or run the *Deploy* workflow with `target: staging`). The pipeline notices that
no application tier exists and runs the first-deployment sequence automatically:

1. create the whole platform with **0 application nodes** (database and ops node come up),
2. run migrations and create the least-privilege database role through the ops node,
3. scale the application tier to its real size,
4. smoke test, Hurl, Playwright, k6.

By hand: `ops/scripts/deploy/deploy.sh staging <sha>` does the same.
If a first deployment is interrupted, just run it again; every step is idempotent.

---

## 2. Everyday operations

### Deploy

Merge to `main`. Watch the *Deploy* workflow; approve the production job when staging and the
performance gate are green.

By hand (identical to what the pipeline runs): `ops/scripts/deploy/deploy.sh production <sha>`
(add `--plan-only` first to see what Terraform would change).
Exit codes: `0` live, `1` failed and automatically rolled back, `3` failed **and** the rollback
failed (page a human: section 4).

### Roll back

* GitHub: *Actions, Rollback, Run workflow* (environment, optional sha). Rolls backend **and**
  frontend back to the previous release.
* CLI: `ops/scripts/runtime/rollback.sh <env> [sha]` then
  `ops/scripts/deploy/frontend-release.sh <env> <sha>`.

The database is not rolled back: migrations are expand-only, so old code runs on the new schema.

### Status

```bash
ops/scripts/runtime/status.sh <env>     # release, ASG, targets, database, backups, alarms in ALARM
```

### Scale

```bash
ops/scripts/runtime/scale.sh production 8                 # set desired capacity within min..max
ops/scripts/runtime/scale.sh production 14 --max 20 --yes # raise the ceiling first (runtime override)
```

Auto Scaling handles normal load. A `--min/--max` change lasts until the next deploy; make it
permanent in `envs/<env>/main.tf`.

### Stop and start (save money on staging)

```bash
ops/scripts/runtime/stop.sh staging --stop-db     # app tier to zero, database stopped (single-AZ only)
ops/scripts/runtime/start.sh staging              # database up, capacity restored, waits for health
```

Production is protected: it needs `ALLOW_PRODUCTION_STOP=yes` **and** `--yes`.

### Restart without a release (rotate a secret, recycle nodes)

```bash
ops/scripts/runtime/restart.sh <env>              # rolling replacement of every node, zero downtime
```

### Shell on a node (rarely needed)

```bash
aws ssm start-session --target <instance-id>      # audited; there is no SSH
```

---

## 3. Looking at the system

```bash
ops/scripts/runtime/logs.sh <env> app --errors --since 30m --follow   # API errors, all nodes
ops/scripts/runtime/logs.sh <env> app --slow --since 2h               # slow SQL
ops/scripts/runtime/logs.sh <env> db|ops|system|cloudfront|waf|flow --since 1h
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
| `deploy-guard-*` fired during a rollout | the new release raised 5xx or p99 | Nothing: the refresh is rolling back by itself. Then read `logs.sh <env> app --errors`; fix forward in a new commit. |
| `deploy.sh` exited 3 | rollout failed and rollback did not complete | `status.sh`; `aws autoscaling describe-instance-refreshes`; re-run `rollback.sh <env>`; as a last resort `scale.sh` to bring healthy nodes. |
| `unhealthy-hosts` / `in-service-below-minimum` | bad node, bad release, dependency down | `logs.sh <env> system`, `logs.sh <env> app`; Auto Scaling replaces failed nodes; `restart.sh` if a fleet-wide state is suspect. |
| `api-latency-anomaly`, p99 high | database, saturation, a slow query | Dashboard: slow routes and RDS widgets; `logs.sh <env> app --slow`; RDS Performance Insights; `scale.sh` out if CPU-bound. |
| `rds-cpu-high`, `rds-connections-high` | expensive query or too many connections | Performance Insights for the top SQL; check recent migration; scale the instance class; RDS Proxy long term. |
| `rds-free-storage-low` | growth faster than autoscaling | Raise `db_max_allocated_storage_gb`; find the biggest tables. |
| `daily-dump-missed` | ops node down or the backup job failing | `logs.sh <env> ops --since 24h`; check the ASG `conduit-<env>-ops` has one InService node; run `conduit-db-backup` through SSM. |
| `restore-verification-missed` | the weekly restore test failed or did not run | `logs.sh <env> ops`; treat as "backups unproven" until a verification succeeds. |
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

1. Stop writes: `ops/scripts/runtime/stop.sh <env>`.
2. Open a session on the ops node (`aws ssm start-session --target <ops-instance-id>`) and run
   `sudo conduit-db-restore --from latest` (restores into a **new** database, `conduit_restored`,
   and leaves the live one untouched). Inspect it.
3. `sudo conduit-db-restore --from latest --swap` renames `conduit` to `conduit_old_<timestamp>`
   and the restored copy to `conduit` (reversible by renaming back).
4. `ops/scripts/runtime/start.sh <env>`, then `status.sh`.

### Restore the database: point in time (to any second of the last 35 days)

```bash
ops/scripts/backup/rds-pitr-restore.sh <env> --time 2026-12-08T09:41:00Z
```

Creates a **new** RDS instance (same subnet group, security groups, parameters, KMS key).
Verify it, then repoint the application (Terraform `db` identifier or `conduit-db-restore` from
that instance) as above. The damaged instance is kept for forensics until you delete it.

### Disaster recovery drill (region lost; practise quarterly)

> **Requires `enable_dr_copy = true`.** With the current single-region setting there is no copy
> outside the primary region, so this drill does not apply; the regional-loss risk is accepted
> (see `architecture/ARCHITECTURE.md`, section 7).
>
> **Status: a documented procedure, not an automated or yet-rehearsed one.** With copies on, the
> data is protected cross-region (AWS Backup copy, replicated dump bucket) but the *rebuild* is manual.
> Known prerequisites that are not automated: the AMI must exist in the DR region (copy it, or
> add `ami_regions` to the Packer template), and the Terraform state and artifact buckets live
> in the primary region, so a regional loss means applying with a fresh state in the DR region.
> Expect the first drill to find more; fix them and update this section.

`<dr-region>` is the value of `dr_region` / `AWS_DR_REGION`, which holds the replicated dump
bucket and a copy of the AWS Backup recovery points.

1. Bake the AMI in the DR region (run the Packer step with `region=<dr-region>`) or copy the AMI.
2. Apply `envs/production` with `region=<dr-region>` and `first_deploy=true` (local state or a
   state bucket in the DR region) to get VPC, empty RDS, ops node.
3. Restore the newest dump from the DR bucket (`conduit-db-restore --from s3://<dr-bucket>/<key>`),
   or restore the AWS Backup recovery point into the new instance.
4. Run `deploy.sh` normally to start the application tier, switch DNS.
5. Record the elapsed time (RTO) and the age of the restored data (RPO) and compare with
   `architecture/ARCHITECTURE.md`.

---

## 6. Changing things safely

* **Infrastructure**: change Terraform, open a PR, read the posted plan, merge; deployment applies it.
  Never change production by hand in the console (the next apply would revert it, and CI will
  show the drift in its PR plan).
* **Database schema**: expand in one release, contract in the next. A breaking migration needs
  `[destructive-migration-ok]` in a commit message and a reason.
* **Image / OS**: edit `infra/ansible`; the next release bakes it in and rolls it out.
* **Dependencies**: Dependabot PRs go through the same pipeline.

## 7. Tear down

```bash
# the environment (staging; production has deletion protection and a vault lock by design)
tofu -chdir=infra/terraform/envs/staging destroy -var ami_id=x -var release_sha=x -var artifacts_bucket=<bucket>
# bootstrap last, after emptying the state, artifact and dump buckets
```

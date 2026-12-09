# Non-secret configuration for staging. Release inputs (ami_id, release_sha) are
# passed by the pipeline / ops/scripts/deploy/deploy.sh and are not stored here.
#
# Region: the single switch is the AWS_REGION GitHub variable (or environment variable
# for ops scripts). The pipeline and deploy.sh pass it as -var region=... and as the
# backend region, so this value only matters for a manual `tofu plan`. Keep it equal
# to the region the bootstrap stack was applied in (the state bucket lives there).
region = "eu-north-1"

# This AWS account (Free plan, home region eu-north-1) denies regional services in
# any other region, so backups stay in the primary region (RDS PITR, AWS Backup,
# pg_dump to a versioned bucket, weekly restore test). On an account without that
# restriction, set enable_dr_copy = true and dr_region (e.g. "eu-central-1"), or
# set the AWS_DR_REGION GitHub variable.
enable_dr_copy = false

# Shared artifact bucket created by infra/terraform/bootstrap (conduit-artifacts-<account-id>).
# Override with -var artifacts_bucket=... or edit once after bootstrap.
artifacts_bucket = "conduit-artifacts-REPLACE_WITH_ACCOUNT_ID"

# e.g. domain_name = "staging.conduit.example.com" with the zone id of example.com.
# Leave empty to get a working https://<id>.cloudfront.net URL (ALB origin is then HTTP + secret header).
domain_name     = ""
route53_zone_id = ""

alert_email = ""

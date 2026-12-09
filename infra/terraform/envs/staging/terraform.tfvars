# Non-secret configuration for staging. Release inputs (ami_id, release_sha) are
# passed by the pipeline / ops/scripts/deploy/deploy.sh and are not stored here.
region = "eu-north-1"

# This AWS account (Free plan, home region eu-north-1) denies regional services in
# any other region, so backups stay in eu-north-1 (RDS PITR, AWS Backup, pg_dump to
# a versioned bucket, weekly restore test). On an account without that restriction,
# set dr_region = "eu-central-1" and enable_dr_copy = true for cross-region copies.
dr_region      = "eu-north-1"
enable_dr_copy = false

# Shared artifact bucket created by infra/terraform/bootstrap (conduit-artifacts-<account-id>).
# Override with -var artifacts_bucket=... or edit once after bootstrap.
artifacts_bucket = "conduit-artifacts-REPLACE_WITH_ACCOUNT_ID"

# e.g. domain_name = "staging.conduit.example.com" with the zone id of example.com.
# Leave empty to get a working https://<id>.cloudfront.net URL (ALB origin is then HTTP + secret header).
domain_name     = ""
route53_zone_id = ""

alert_email = ""

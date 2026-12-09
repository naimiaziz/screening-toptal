# Non-secret configuration for production. Release inputs (ami_id, release_sha) are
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

# Production should have a real domain: domain_name = "conduit.example.com".
# This enables TLS between CloudFront and the ALB (origin.<domain>) and ACM certs.
domain_name     = ""
route53_zone_id = ""

alert_email = ""

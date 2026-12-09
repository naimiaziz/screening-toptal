# Non-secret configuration for production. Release inputs (ami_id, release_sha) are
# passed by the pipeline / ops/scripts/deploy/deploy.sh and are not stored here.
region    = "eu-west-1"
dr_region = "eu-central-1"

# Shared artifact bucket created by infra/terraform/bootstrap (conduit-artifacts-<account-id>).
# Override with -var artifacts_bucket=... or edit once after bootstrap.
artifacts_bucket = "conduit-artifacts-REPLACE_WITH_ACCOUNT_ID"

# Production should have a real domain: domain_name = "conduit.example.com".
# This enables TLS between CloudFront and the ALB (origin.<domain>) and ACM certs.
domain_name     = ""
route53_zone_id = ""

alert_email = ""

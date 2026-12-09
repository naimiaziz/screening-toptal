# Non-secret configuration for staging. Release inputs (ami_id, release_sha) are
# passed by the pipeline / ops/scripts/deploy/deploy.sh and are not stored here.
region    = "eu-west-1"
dr_region = "eu-central-1"

# Shared artifact bucket created by infra/terraform/bootstrap (conduit-artifacts-<account-id>).
# Override with -var artifacts_bucket=... or edit once after bootstrap.
artifacts_bucket = "conduit-artifacts-REPLACE_WITH_ACCOUNT_ID"

# e.g. domain_name = "staging.conduit.example.com" with the zone id of example.com.
# Leave empty to get a working https://<id>.cloudfront.net URL (ALB origin is then HTTP + secret header).
domain_name     = ""
route53_zone_id = ""

alert_email = ""

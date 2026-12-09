# Remaining backend settings; the bucket is passed with -backend-config="bucket=..."
# S3 native state locking (no DynamoDB table needed) + encryption at rest.
key          = "envs/production/terraform.tfstate"
region       = "eu-north-1"
encrypt      = true
use_lockfile = true

output "state_bucket" {
  description = "Use as -backend-config=\"bucket=...\" for platform/ and service/."
  value       = aws_s3_bucket.state.id
}

output "artifacts_bucket" {
  description = "Set as the ARTIFACTS_BUCKET repository variable."
  value       = aws_s3_bucket.artifacts.id
}

output "ecr_repositories" {
  description = "Repository URLs; images are tagged with the git sha (immutable)."
  value       = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "role_arns" {
  description = "Set as repository variables AWS_ROLE_PLAN / AWS_ROLE_BUILD / AWS_ROLE_STAGING / AWS_ROLE_PRODUCTION."
  value = {
    plan       = aws_iam_role.plan.arn
    build      = aws_iam_role.build.arn
    staging    = aws_iam_role.deploy["staging"].arn
    production = aws_iam_role.deploy["production"].arn
  }
}

output "state_bucket" {
  description = "Use as -backend-config=\"bucket=...\" for envs/*."
  value       = aws_s3_bucket.state.id
}

output "artifacts_bucket" {
  description = "Set as the ARTIFACTS_BUCKET repository variable and in envs/*/terraform.tfvars."
  value       = aws_s3_bucket.artifacts.id
}

output "packer_vpc_id" {
  value = aws_vpc.build.id
}

output "packer_subnet_id" {
  description = "Set as the PACKER_SUBNET_ID repository variable."
  value       = aws_subnet.build.id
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

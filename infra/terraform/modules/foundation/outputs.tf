output "kms_key_arn" {
  value = aws_kms_key.this.arn
}

output "kms_key_id" {
  value = aws_kms_key.this.key_id
}

output "alerts_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "logs_bucket" {
  description = "Resolves only after the ALB log-delivery bucket policy exists."
  value       = aws_s3_bucket.logs.id
  depends_on  = [aws_s3_bucket_policy.logs]
}

output "log_group_app" {
  value = aws_cloudwatch_log_group.app.name
}

output "log_group_system" {
  value = aws_cloudwatch_log_group.system.name
}

output "log_group_ops" {
  value = aws_cloudwatch_log_group.ops.name
}

output "log_group_arns" {
  value = [
    aws_cloudwatch_log_group.app.arn,
    aws_cloudwatch_log_group.system.arn,
    aws_cloudwatch_log_group.ops.arn,
  ]
}

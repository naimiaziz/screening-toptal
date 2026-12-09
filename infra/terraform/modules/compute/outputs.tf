output "alb_arn" {
  value = aws_lb.this.arn
}

output "alb_arn_suffix" {
  value = aws_lb.this.arn_suffix
}

output "alb_dns_name" {
  value = aws_lb.this.dns_name
}

output "origin_domain" {
  description = "Domain name CloudFront should use as the API origin."
  value       = local.tls_enabled ? var.origin_fqdn : aws_lb.this.dns_name
}

output "tls_enabled" {
  value = local.tls_enabled
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.app.arn_suffix
}

output "app_asg_name" {
  value = aws_autoscaling_group.app.name
}

output "ops_asg_name" {
  value = aws_autoscaling_group.ops.name
}

output "app_role_arn" {
  value = aws_iam_role.app.arn
}

output "ops_role_arn" {
  value = aws_iam_role.ops.arn
}

output "jwt_secret_arn" {
  value = aws_secretsmanager_secret.jwt.arn
}

output "guard_alarm_names" {
  value = [
    aws_cloudwatch_metric_alarm.guard_5xx.alarm_name,
    aws_cloudwatch_metric_alarm.guard_latency.alarm_name,
  ]
}

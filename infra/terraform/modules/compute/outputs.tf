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

output "cluster_name" {
  value = aws_ecs_cluster.this.name
}

output "service_name" {
  description = "Name the API service gets in infra/terraform/service (fixed by convention so monitoring can be created first)."
  value       = local.service_name
}

output "ecs_events_log_group" {
  value = aws_cloudwatch_log_group.ecs_events.name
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

# Everything the per-release service stack needs, in one object
# (read there through terraform_remote_state).
output "service_inputs" {
  value = {
    environment              = var.environment
    name                     = var.name
    cluster_name             = aws_ecs_cluster.this.name
    cluster_arn              = aws_ecs_cluster.this.arn
    service_name             = local.service_name
    families                 = local.families
    target_group_arn         = aws_lb_target_group.app.arn
    app_port                 = var.app_port
    app_subnet_ids           = var.app_subnet_ids
    sg_app_id                = var.sg_app_id
    sg_ops_id                = var.sg_ops_id
    execution_role_arn       = aws_iam_role.execution.arn
    api_task_role_arn        = aws_iam_role.api_task.arn
    tools_task_role_arn      = aws_iam_role.tools_task.arn
    scheduler_role_arn       = aws_iam_role.scheduler.arn
    log_group_app            = var.log_group_app
    log_group_ops            = var.log_group_ops
    db_app_secret_arn        = var.db_app_secret_arn
    db_master_secret_arn     = var.db_master_secret_arn
    jwt_secret_arn           = aws_secretsmanager_secret.jwt.arn
    dumps_bucket             = var.dumps_bucket
    cors_origin              = var.cors_origin
    guard_alarm_names        = [aws_cloudwatch_metric_alarm.guard_5xx.alarm_name, aws_cloudwatch_metric_alarm.guard_latency.alarm_name]
    api_cpu                  = var.api_cpu
    api_memory               = var.api_memory
    api_min_tasks            = var.api_min_tasks
    api_max_tasks            = var.api_max_tasks
    use_fargate_spot         = var.use_fargate_spot
    cpu_architecture         = var.cpu_architecture
    enable_exec              = var.enable_exec
    target_cpu_percent       = var.target_cpu_percent
    target_requests_per_task = var.target_requests_per_task
    alb_arn_suffix           = aws_lb.this.arn_suffix
    target_group_arn_suffix  = aws_lb_target_group.app.arn_suffix
  }
}

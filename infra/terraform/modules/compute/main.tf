# Application tier: ALB -> ECS Fargate service (the service itself, its task
# definitions and schedules live in infra/terraform/service, applied per release).
#
# This module owns everything that does NOT change with a release: the load
# balancer and target group, the ECS cluster, the IAM roles tasks run with, the
# JWT secret, the deploy-guard alarms and the ECS event log. Sizing for the API
# service is decided here (per environment) and handed to the service stack.
#
# Deployments are *replacements*: a new image digest => new task definition revision
# => ECS rolling deployment (launch-before-terminate, ALB health gated, circuit
# breaker + alarm rollback). Nothing is ever patched in place.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  account_id   = data.aws_caller_identity.current.account_id
  region       = data.aws_region.current.region
  partition    = data.aws_partition.current.partition
  tls_enabled  = var.origin_fqdn != ""
  cluster_name = var.name
  service_name = "${var.name}-api"
  families     = { for f in ["api", "tools", "backup", "verify"] : f => "${var.name}-${f}" }
  task_def_arn = "arn:${local.partition}:ecs:${local.region}:${local.account_id}:task-definition"
}

# ---------------------------------------------------------------------------
# JWT signing secret (generated here, only readable by the API task execution role)
# ---------------------------------------------------------------------------
resource "random_password" "jwt" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret" "jwt" {
  name                    = "conduit/${var.environment}/app/jwt"
  description             = "JWT signing secret for the Conduit API"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = var.secret_recovery_days
}

resource "aws_secretsmanager_secret_version" "jwt" {
  secret_id     = aws_secretsmanager_secret.jwt.id
  secret_string = random_password.jwt.result
}

# ---------------------------------------------------------------------------
# TLS between CloudFront and the ALB (only when a domain is configured)
# ---------------------------------------------------------------------------
resource "aws_acm_certificate" "origin" {
  count             = local.tls_enabled ? 1 : 0
  domain_name       = var.origin_fqdn
  validation_method = "DNS"
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "origin_validation" {
  for_each = local.tls_enabled ? {
    for dvo in aws_acm_certificate.origin[0].domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  } : {}

  zone_id         = var.route53_zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "origin" {
  count                   = local.tls_enabled ? 1 : 0
  certificate_arn         = aws_acm_certificate.origin[0].arn
  validation_record_fqdns = [for r in aws_route53_record.origin_validation : r.fqdn]
}

# ---------------------------------------------------------------------------
# Load balancer
# ---------------------------------------------------------------------------
resource "aws_lb" "this" {
  name                       = "${var.name}-alb"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = var.public_subnet_ids
  security_groups            = [var.sg_alb_id]
  drop_invalid_header_fields = true
  enable_deletion_protection = var.deletion_protection
  idle_timeout               = 60
  enable_http2               = true

  access_logs {
    bucket  = var.logs_bucket
    prefix  = "alb"
    enabled = true
  }
}

resource "aws_lb_target_group" "app" {
  name                          = "${var.name}-app"
  vpc_id                        = var.vpc_id
  port                          = var.app_port
  protocol                      = "HTTP"
  target_type                   = "ip" # Fargate tasks (awsvpc) register by IP
  deregistration_delay          = 30
  slow_start                    = 30
  load_balancing_algorithm_type = "round_robin"

  health_check {
    path                = "/health"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_listener" "this" {
  load_balancer_arn = aws_lb.this.arn
  port              = local.tls_enabled ? 443 : 80
  protocol          = local.tls_enabled ? "HTTPS" : "HTTP"
  ssl_policy        = local.tls_enabled ? "ELBSecurityPolicy-TLS13-1-2-2021-06" : null
  certificate_arn   = local.tls_enabled ? aws_acm_certificate_validation.origin[0].certificate_arn : null

  # Anything that did not come through CloudFront (no secret header) is refused.
  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "forbidden"
      status_code  = "403"
    }
  }
}

resource "aws_lb_listener_rule" "from_cloudfront" {
  listener_arn = aws_lb_listener.this.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }

  condition {
    http_header {
      http_header_name = "X-Origin-Verify"
      values           = [var.origin_verify_secret]
    }
  }
}

resource "aws_route53_record" "origin" {
  count   = local.tls_enabled ? 1 : 0
  zone_id = var.route53_zone_id
  name    = var.origin_fqdn
  type    = "A"
  alias {
    name                   = aws_lb.this.dns_name
    zone_id                = aws_lb.this.zone_id
    evaluate_target_health = true
  }
}

# ---------------------------------------------------------------------------
# ECS cluster
# ---------------------------------------------------------------------------
resource "aws_ecs_cluster" "this" {
  name = local.cluster_name

  setting {
    name  = "containerInsights"
    value = var.container_insights ? "enabled" : "disabled"
  }
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
  }
}

# ECS task and service events (task stopped reasons, failed placements, deployment
# state changes) are kept in CloudWatch Logs, so "why did my task die" is answered
# long after the task is gone. EventBridge only delivers to groups under /aws/events/.
resource "aws_cloudwatch_log_group" "ecs_events" {
  name              = "/aws/events/conduit/${var.environment}/ecs"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_cloudwatch_event_rule" "ecs_events" {
  name        = "${var.name}-ecs-events"
  description = "ECS task/service/deployment events of ${local.cluster_name}"
  event_pattern = jsonencode({
    source      = ["aws.ecs"]
    detail-type = ["ECS Task State Change", "ECS Service Action", "ECS Deployment State Change"]
    resources = [
      { prefix = "arn:${local.partition}:ecs:${local.region}:${local.account_id}:task/${local.cluster_name}/" },
      { prefix = "arn:${local.partition}:ecs:${local.region}:${local.account_id}:service/${local.cluster_name}/" },
    ]
  })
}

resource "aws_cloudwatch_event_target" "ecs_events" {
  rule = aws_cloudwatch_event_rule.ecs_events.name
  arn  = aws_cloudwatch_log_group.ecs_events.arn
}

data "aws_iam_policy_document" "events_to_logs" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.ecs_events.arn}:*"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com", "delivery.logs.amazonaws.com"]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "events_to_logs" {
  policy_name     = "${var.name}-ecs-events-to-logs"
  policy_document = data.aws_iam_policy_document.events_to_logs.json
}

# Network settings for one-off tasks (migrations, manual backups/restores), read by
# ops/scripts so they need no Terraform state to start a task.
resource "aws_ssm_parameter" "tools_network" {
  name = "/conduit/${var.environment}/ecs/tools-network"
  type = "String"
  value = jsonencode({
    awsvpcConfiguration = {
      subnets        = var.app_subnet_ids
      securityGroups = [var.sg_ops_id]
      assignPublicIp = "DISABLED"
    }
  })
}

# ---------------------------------------------------------------------------
# IAM, least privilege. No SSH anywhere: ECS Exec (audited, through SSM) only.
#   execution role  - ECS agent: pull images, write logs, inject the API's secrets
#   api task role   - what the API process may call (nothing but ECS Exec)
#   tools task role - migrations / backups / restore checks
#   scheduler role  - EventBridge Scheduler starting the backup and verify tasks
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${local.partition}:ecs:${local.region}:${local.account_id}:*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = "${var.name}-ecs-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy_attachment" "execution_managed" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "execution" {
  statement {
    sid       = "InjectApiSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.db_app_secret_arn, aws_secretsmanager_secret.jwt.arn]
  }
  statement {
    sid       = "DecryptSecrets"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "execution" {
  name   = "inject-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution.json
}

data "aws_iam_policy_document" "ecs_exec" {
  statement {
    sid = "EcsExecChannel"
    actions = [
      "ssmmessages:CreateControlChannel", "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel", "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role" "api_task" {
  name               = "${var.name}-ecs-api"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy" "api_task" {
  name   = "api"
  role   = aws_iam_role.api_task.id
  policy = data.aws_iam_policy_document.ecs_exec.json
}

data "aws_iam_policy_document" "tools_task" {
  source_policy_documents = [data.aws_iam_policy_document.ecs_exec.json]

  statement {
    sid       = "ReadDbSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.db_master_secret_arn, var.db_app_secret_arn]
  }
  statement {
    sid       = "WriteAndReadDumps"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:AbortMultipartUpload"]
    resources = ["arn:${local.partition}:s3:::${var.dumps_bucket}/*"]
  }
  statement {
    sid       = "ListDumps"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:${local.partition}:s3:::${var.dumps_bucket}"]
  }
  statement {
    sid       = "UseKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey", "kms:Encrypt", "kms:DescribeKey"]
    resources = [var.kms_key_arn]
  }
  statement {
    sid       = "PublishJobMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["Conduit/Backup"]
    }
  }
}

resource "aws_iam_role" "tools_task" {
  name               = "${var.name}-ecs-tools"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy" "tools_task" {
  name   = "tools"
  role   = aws_iam_role.tools_task.id
  policy = data.aws_iam_policy_document.tools_task.json
}

data "aws_iam_policy_document" "scheduler_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

data "aws_iam_policy_document" "scheduler" {
  statement {
    sid       = "RunScheduledJobs"
    actions   = ["ecs:RunTask"]
    resources = ["${local.task_def_arn}/${local.families.backup}:*", "${local.task_def_arn}/${local.families.verify}:*"]
    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [aws_ecs_cluster.this.arn]
    }
  }
  statement {
    sid       = "TagJobs"
    actions   = ["ecs:TagResource"]
    resources = ["*"]
  }
  statement {
    sid       = "PassTaskRoles"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.execution.arn, aws_iam_role.tools_task.arn]
  }
}

resource "aws_iam_role" "scheduler" {
  name               = "${var.name}-ecs-scheduler"
  assume_role_policy = data.aws_iam_policy_document.scheduler_assume.json
}

resource "aws_iam_role_policy" "scheduler" {
  name   = "run-jobs"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler.json
}

# ---------------------------------------------------------------------------
# Deployment guard alarms: an ECS deployment rolls itself back if either fires
# (wired into the service's deployment alarms in infra/terraform/service).
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "guard_5xx" {
  alarm_name          = "${var.name}-deploy-guard-5xx-rate"
  alarm_description   = "Target 5xx rate above 5% (also rolls back an in-flight ECS deployment)"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 5
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alerts_topic_arn]

  metric_query {
    id          = "rate"
    expression  = "IF(requests > 20, 100 * errors / requests, 0)"
    label       = "5xx rate (%)"
    return_data = true
  }
  metric_query {
    id = "errors"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "HTTPCode_Target_5XX_Count"
      period      = 60
      stat        = "Sum"
      dimensions = {
        LoadBalancer = aws_lb.this.arn_suffix
        TargetGroup  = aws_lb_target_group.app.arn_suffix
      }
    }
  }
  metric_query {
    id = "requests"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "RequestCount"
      period      = 60
      stat        = "Sum"
      dimensions = {
        LoadBalancer = aws_lb.this.arn_suffix
        TargetGroup  = aws_lb_target_group.app.arn_suffix
      }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "guard_latency" {
  alarm_name          = "${var.name}-deploy-guard-latency-p99"
  alarm_description   = "Target response time p99 above ${var.latency_p99_threshold_seconds}s (also rolls back an in-flight ECS deployment)"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  extended_statistic  = "p99"
  period              = 60
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.latency_p99_threshold_seconds
  # ECS keeps a deployment IN_PROGRESS for period x evaluation_periods of its alarms before
  # marking it COMPLETED: 3 x 60s keeps that watch window at ~3 min (was 5 min).
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alerts_topic_arn]
  dimensions = {
    LoadBalancer = aws_lb.this.arn_suffix
    TargetGroup  = aws_lb_target_group.app.arn_suffix
  }
}

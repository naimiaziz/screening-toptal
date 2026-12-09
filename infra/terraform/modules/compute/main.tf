# Application tier: ALB -> Auto Scaling Group of immutable, SSM-only app nodes,
# plus a single self-healing "ops" node that runs migrations and backups.
#
# Deployments are *replacements*: a new AMI changes the launch template, which
# triggers an ASG instance refresh (launch-before-terminate, health gated, with
# automatic rollback on alarm). Nothing is ever patched in place.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id  = data.aws_caller_identity.current.account_id
  region      = data.aws_region.current.region
  tls_enabled = var.origin_fqdn != ""
  app_asg     = "${var.name}-app"
  ops_asg     = "${var.name}-ops"

  user_data_common = {
    environment         = var.environment
    region              = local.region
    app_port            = var.app_port
    db_app_secret_arn   = var.db_app_secret_arn
    db_master_secret_id = var.db_master_secret_arn
    jwt_secret_arn      = aws_secretsmanager_secret.jwt.arn
    log_group_app       = var.log_group_app
    log_group_system    = var.log_group_system
    log_group_ops       = var.log_group_ops
    dumps_bucket        = var.dumps_bucket
    artifacts_bucket    = var.artifacts_bucket
    cors_origin         = var.cors_origin
    node_ssl_mode       = "require"
  }
}

# ---------------------------------------------------------------------------
# JWT signing secret (generated here, only readable by app nodes)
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
  target_type                   = "instance"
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
# IAM: two roles, least privilege. No SSH anywhere - SSM Session Manager only.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "node_common" {
  statement {
    sid       = "ShipLogs"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = flatten([for arn in var.log_group_arns : [arn, "${arn}:*"]])
  }
  statement {
    sid       = "DescribeLogGroups"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
  statement {
    sid       = "PublishMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["CWAgent", "Conduit/App", "Conduit/Backup"]
    }
  }
  statement {
    sid       = "AgentMetadata"
    actions   = ["ec2:DescribeTags", "ec2:DescribeVolumes"]
    resources = ["*"]
  }
  statement {
    sid       = "DecryptSecrets"
    actions   = ["kms:Decrypt", "kms:DescribeKey"]
    resources = [var.kms_key_arn]
  }
}

data "aws_iam_policy_document" "app" {
  source_policy_documents = [data.aws_iam_policy_document.node_common.json]

  statement {
    sid       = "ReadAppSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.db_app_secret_arn, aws_secretsmanager_secret.jwt.arn]
  }
  statement {
    sid       = "ReportOwnHealth"
    actions   = ["autoscaling:SetInstanceHealth"]
    resources = ["arn:aws:autoscaling:${local.region}:${local.account_id}:autoScalingGroup:*:autoScalingGroupName/${local.app_asg}"]
  }
}

data "aws_iam_policy_document" "ops" {
  source_policy_documents = [data.aws_iam_policy_document.node_common.json]

  statement {
    sid       = "ReadDbSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.db_master_secret_arn, var.db_app_secret_arn]
  }
  statement {
    sid       = "ReadReleaseArtifacts"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.artifacts_bucket}/releases/*"]
  }
  statement {
    sid       = "WriteAndReadDumps"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:AbortMultipartUpload"]
    resources = ["arn:aws:s3:::${var.dumps_bucket}/*"]
  }
  statement {
    sid       = "ListDumps"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:aws:s3:::${var.dumps_bucket}"]
  }
  statement {
    sid       = "EncryptDumps"
    actions   = ["kms:GenerateDataKey", "kms:Encrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role" "app" {
  name               = "${var.name}-app-node"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy" "app" {
  name   = "app-node"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.app.json
}

resource "aws_iam_role_policy_attachment" "app_ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "app" {
  name = "${var.name}-app-node"
  role = aws_iam_role.app.name
}

resource "aws_iam_role" "ops" {
  name               = "${var.name}-ops-node"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy" "ops" {
  name   = "ops-node"
  role   = aws_iam_role.ops.id
  policy = data.aws_iam_policy_document.ops.json
}

resource "aws_iam_role_policy_attachment" "ops_ssm" {
  role       = aws_iam_role.ops.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ops" {
  name = "${var.name}-ops-node"
  role = aws_iam_role.ops.name
}

# ---------------------------------------------------------------------------
# Launch templates
# ---------------------------------------------------------------------------
resource "aws_launch_template" "app" {
  name_prefix            = "${var.name}-app-"
  image_id               = var.ami_id
  instance_type          = var.app_instance_type
  ebs_optimized          = true
  update_default_version = true
  vpc_security_group_ids = [var.sg_app_id]

  iam_instance_profile {
    arn = aws_iam_instance_profile.app.arn
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  monitoring {
    enabled = true
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.root_volume_gb
      volume_type           = "gp3"
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", merge(local.user_data_common, {
    role     = "app"
    asg_name = local.app_asg
  })))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.name}-app", Role = "app", Environment = var.environment, Release = var.release_sha }
  }
  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.name}-app", Role = "app", Environment = var.environment }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_launch_template" "ops" {
  name_prefix            = "${var.name}-ops-"
  image_id               = var.ami_id
  instance_type          = var.ops_instance_type
  ebs_optimized          = true
  update_default_version = true
  vpc_security_group_ids = [var.sg_ops_id]

  iam_instance_profile {
    arn = aws_iam_instance_profile.ops.arn
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  monitoring {
    enabled = true
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.ops_volume_gb
      volume_type           = "gp3"
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", merge(local.user_data_common, {
    role     = "ops"
    asg_name = local.ops_asg
  })))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.name}-ops", Role = "ops", Environment = var.environment, Release = var.release_sha }
  }
  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.name}-ops", Role = "ops", Environment = var.environment }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ---------------------------------------------------------------------------
# Auto Scaling groups
# ---------------------------------------------------------------------------
resource "aws_autoscaling_group" "app" {
  name                      = local.app_asg
  min_size                  = var.app_min_size
  max_size                  = var.app_max_size
  desired_capacity          = var.app_desired_size
  vpc_zone_identifier       = var.app_subnet_ids
  target_group_arns         = [aws_lb_target_group.app.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 180
  default_instance_warmup   = 120
  metrics_granularity       = "1Minute"
  wait_for_capacity_timeout = "0"
  termination_policies      = ["OldestLaunchTemplate", "OldestInstance"]

  enabled_metrics = [
    "GroupMinSize", "GroupMaxSize", "GroupDesiredCapacity", "GroupInServiceInstances",
    "GroupPendingInstances", "GroupTerminatingInstances", "GroupTotalInstances",
  ]

  launch_template {
    id      = aws_launch_template.app.id
    version = aws_launch_template.app.latest_version
  }

  # A new AMI => new launch-template version => rolling replacement.
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 100 # never drop below current capacity
      max_healthy_percentage = 200 # launch new nodes before terminating old ones
      instance_warmup        = "120"
      auto_rollback          = true
      alarm_specification {
        alarms = [
          aws_cloudwatch_metric_alarm.guard_5xx.alarm_name,
          aws_cloudwatch_metric_alarm.guard_latency.alarm_name,
        ]
      }
    }
  }

  dynamic "tag" {
    for_each = { Name = "${var.name}-app", Role = "app", Environment = var.environment }
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    # Capacity is owned by autoscaling and by ops/scripts/runtime/scale.sh.
    ignore_changes = [desired_capacity]
  }
}

resource "aws_autoscaling_policy" "cpu" {
  name                      = "${var.name}-cpu-target"
  autoscaling_group_name    = aws_autoscaling_group.app.name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 120
  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.target_cpu_percent
  }
}

resource "aws_autoscaling_policy" "requests" {
  name                      = "${var.name}-requests-target"
  autoscaling_group_name    = aws_autoscaling_group.app.name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 120
  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = "${aws_lb.this.arn_suffix}/${aws_lb_target_group.app.arn_suffix}"
    }
    target_value = var.target_requests_per_instance
  }
}

# Ops node: exactly one, replaced automatically if it dies or the AMI changes.
resource "aws_autoscaling_group" "ops" {
  name                      = local.ops_asg
  min_size                  = var.ops_enabled ? 1 : 0
  max_size                  = 1
  desired_capacity          = var.ops_enabled ? 1 : 0
  vpc_zone_identifier       = var.app_subnet_ids
  health_check_type         = "EC2"
  health_check_grace_period = 120
  wait_for_capacity_timeout = "0"

  launch_template {
    id      = aws_launch_template.ops.id
    version = aws_launch_template.ops.latest_version
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 0
      instance_warmup        = "60"
    }
  }

  dynamic "tag" {
    for_each = { Name = "${var.name}-ops", Role = "ops", Environment = var.environment }
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }
}

# ---------------------------------------------------------------------------
# Deployment guard alarms: an instance refresh rolls itself back if either fires.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "guard_5xx" {
  alarm_name          = "${var.name}-deploy-guard-5xx-rate"
  alarm_description   = "Target 5xx rate above 5% (also rolls back an in-flight instance refresh)"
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
  alarm_description   = "Target response time p99 above ${var.latency_p99_threshold_seconds}s (also rolls back an in-flight instance refresh)"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  extended_statistic  = "p99"
  period              = 60
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.latency_p99_threshold_seconds
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alerts_topic_arn]
  dimensions = {
    LoadBalancer = aws_lb.this.arn_suffix
    TargetGroup  = aws_lb_target_group.app.arn_suffix
  }
}

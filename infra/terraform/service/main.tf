module "env" {
  source = "../modules/env"

  stack           = "service"
  region_override = var.region
}

data "aws_caller_identity" "current" {}

locals {
  environment = module.env.environment
  cfg         = module.env.cfg
  region      = module.env.region
}

# SERVICE STACK: what changes with every release. Applied by ops/scripts/deploy/deploy.sh
# with the image digests of one commit; the six platform layers (foundation ... operations, same
# workspace) hold everything else and are applied only when infrastructure code changes.
#
#   task definitions  api (service), tools (migrations + ad-hoc jobs), backup, verify
#   ECS service       rolling, ALB health gated, circuit breaker + alarm rollback
#   autoscaling       CPU and requests-per-task target tracking
#   schedules         daily backup, weekly restore verification (EventBridge Scheduler)
#   bookkeeping       SSM parameters with the running release, read by the ops scripts

# Everything this stack runs on comes from the cluster layer (which already carries the
# database secrets, dumps bucket, log groups... it was built with).
module "upstream" {
  source = "../modules/upstream"

  bucket      = var.state_bucket != "" ? var.state_bucket : "conduit-tfstate-${data.aws_caller_identity.current.account_id}"
  region      = local.region
  environment = local.environment
  layers      = ["cluster"]
}

locals {
  p = module.upstream.outputs.cluster.service_inputs

  runtime_platform = {
    operatingSystemFamily = "LINUX"
    cpuArchitecture       = local.p.cpu_architecture
  }

  log_options = {
    for k, group in { api = local.p.log_group_app, tools = local.p.log_group_ops } : k => {
      logDriver           = "awslogs"
      options = {
        "awslogs-group"         = group
        "awslogs-region"        = local.region
        "awslogs-stream-prefix" = k
      }
    }
  }

  # Configuration of the tools jobs: secret ARNs and bucket names, never secrets.
  tools_environment = [
    { name = "ENVIRONMENT", value = local.environment },
    { name = "AWS_REGION", value = local.region },
    { name = "AWS_DEFAULT_REGION", value = local.region },
    { name = "DB_APP_SECRET_ARN", value = local.p.db_app_secret_arn },
    { name = "DB_MASTER_SECRET_ARN", value = local.p.db_master_secret_arn },
    { name = "DUMPS_BUCKET", value = local.p.dumps_bucket },
    { name = "APP_VERSION", value = var.release_sha },
  ]

  # One container definition per tools job; only the command differs.
  tools_jobs = {
    tools  = { family = local.p.families.tools, command = ["conduit-migrate"] }
    backup = { family = local.p.families.backup, command = ["conduit-db-backup"] }
    verify = { family = local.p.families.verify, command = ["conduit-verify-backup"] }
  }
}

# ---------------------------------------------------------------------------
# API
# ---------------------------------------------------------------------------
resource "aws_ecs_task_definition" "api" {
  family                   = local.p.families.api
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = local.p.api_cpu
  memory                   = local.p.api_memory
  execution_role_arn       = local.p.execution_role_arn
  task_role_arn            = local.p.api_task_role_arn

  runtime_platform {
    operating_system_family = local.runtime_platform.operatingSystemFamily
    cpu_architecture        = local.runtime_platform.cpuArchitecture
  }

  volume {
    name = "tmp"
  }

  container_definitions = jsonencode([{
    name                   = "api"
    image                  = var.api_image
    essential              = true
    readonlyRootFilesystem = true
    stopTimeout            = 30 # the API drains for up to SHUTDOWN_GRACE_MS (25 s)
    portMappings           = [{ containerPort = local.p.app_port, protocol = "tcp" }]
    mountPoints            = [{ sourceVolume = "tmp", containerPath = "/tmp", readOnly = false }]

    environment = [
      { name = "NODE_ENV", value = "production" },
      { name = "PORT", value = tostring(local.p.app_port) },
      { name = "APP_VERSION", value = var.release_sha },
      { name = "CORS_ORIGIN", value = local.p.cors_origin },
      { name = "SLOW_QUERY_MS", value = "200" },
      { name = "DB_POOL_SIZE", value = "10" },
      { name = "PGSSLMODE", value = "require" },
    ]
    # Injected by the ECS agent with the execution role; the entrypoint assembles DATABASE_URL.
    secrets = [
      { name = "DB_HOST", valueFrom = "${local.p.db_app_secret_arn}:host::" },
      { name = "DB_PORT", valueFrom = "${local.p.db_app_secret_arn}:port::" },
      { name = "DB_NAME", valueFrom = "${local.p.db_app_secret_arn}:dbname::" },
      { name = "DB_USER", valueFrom = "${local.p.db_app_secret_arn}:username::" },
      { name = "DB_PASSWORD", valueFrom = "${local.p.db_app_secret_arn}:password::" },
      { name = "JWT_SECRET", valueFrom = local.p.jwt_secret_arn },
    ]

    # Liveness only (no database): a database failover must not make every task look dead.
    healthCheck = {
      command     = ["CMD", "node", "-e", "fetch('http://127.0.0.1:${local.p.app_port}/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
      interval    = 15
      timeout     = 5
      retries     = 3
      startPeriod = 30
    }

    logConfiguration = local.log_options.api
  }])
}

resource "aws_ecs_service" "api" {
  count = var.api_enabled ? 1 : 0

  name                               = local.p.service_name
  cluster                            = local.p.cluster_arn
  task_definition                    = aws_ecs_task_definition.api.arn
  desired_count                      = local.p.api_min_tasks
  deployment_minimum_healthy_percent = 100 # never below current capacity
  deployment_maximum_percent         = 200 # start new tasks before stopping old ones
  health_check_grace_period_seconds  = 60
  enable_execute_command             = local.p.enable_exec
  enable_ecs_managed_tags            = true
  propagate_tags                     = "SERVICE"
  wait_for_steady_state              = false # deploy.sh waits and decides about rollback
  # Required by the provider to change capacity_provider_strategy (FARGATE <-> FARGATE_SPOT).
  # Only takes effect when the service itself changes, which already means a new deployment.
  force_new_deployment = true

  capacity_provider_strategy {
    capacity_provider = local.p.use_fargate_spot ? "FARGATE_SPOT" : "FARGATE"
    weight            = 1
  }

  network_configuration {
    subnets          = local.p.app_subnet_ids
    security_groups  = [local.p.sg_app_id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = local.p.target_group_arn
    container_name   = "api"
    container_port   = local.p.app_port
  }

  # A deployment that cannot get healthy tasks, or that trips the 5xx / p99 guard
  # alarms, is rolled back by ECS itself.
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  alarms {
    enable      = true
    rollback    = true
    alarm_names = local.p.guard_alarm_names
  }

  lifecycle {
    # Capacity is owned by application autoscaling and ops/scripts/runtime/scale.sh.
    ignore_changes = [desired_count]
  }
}

resource "aws_appautoscaling_target" "api" {
  count = var.api_enabled ? 1 : 0

  service_namespace  = "ecs"
  resource_id        = "service/${local.p.cluster_name}/${aws_ecs_service.api[0].name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = local.p.api_min_tasks
  max_capacity       = local.p.api_max_tasks
}

resource "aws_appautoscaling_policy" "cpu" {
  count = var.api_enabled ? 1 : 0

  name               = "${local.p.name}-api-cpu-target"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.api[0].service_namespace
  resource_id        = aws_appautoscaling_target.api[0].resource_id
  scalable_dimension = aws_appautoscaling_target.api[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = local.p.target_cpu_percent
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}

resource "aws_appautoscaling_policy" "requests" {
  count = var.api_enabled ? 1 : 0

  name               = "${local.p.name}-api-requests-target"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.api[0].service_namespace
  resource_id        = aws_appautoscaling_target.api[0].resource_id
  scalable_dimension = aws_appautoscaling_target.api[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = local.p.target_requests_per_task
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = "${local.p.alb_arn_suffix}/${local.p.target_group_arn_suffix}"
    }
  }
}

# ---------------------------------------------------------------------------
# Tools jobs: migrations (one-off, started by deploy.sh), daily backup, weekly verify
# ---------------------------------------------------------------------------
resource "aws_ecs_task_definition" "tools" {
  for_each = local.tools_jobs

  family                   = each.value.family
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 512
  memory                   = 1024
  execution_role_arn       = local.p.execution_role_arn
  task_role_arn            = local.p.tools_task_role_arn

  runtime_platform {
    operating_system_family = local.runtime_platform.operatingSystemFamily
    cpu_architecture        = local.runtime_platform.cpuArchitecture
  }

  container_definitions = jsonencode([{
    name             = "tools"
    image            = var.tools_image
    essential        = true
    command          = each.value.command
    environment      = local.tools_environment
    logConfiguration = local.log_options.tools
  }])
}

resource "aws_scheduler_schedule" "jobs" {
  for_each = {
    backup = { expression = local.cfg.backup_schedule, description = "Daily logical backup (pg_dump -> S3)" }
    verify = { expression = local.cfg.verify_schedule, description = "Weekly restore verification of the latest dump" }
  }

  name                         = "${local.p.name}-${each.key}"
  description                  = each.value.description
  schedule_expression          = each.value.expression
  schedule_expression_timezone = "UTC"

  flexible_time_window {
    mode                      = "FLEXIBLE"
    maximum_window_in_minutes = 10
  }

  target {
    arn      = local.p.cluster_arn
    role_arn = local.p.scheduler_role_arn

    ecs_parameters {
      task_definition_arn = aws_ecs_task_definition.tools[each.key].arn
      launch_type         = "FARGATE"
      task_count          = 1

      network_configuration {
        subnets          = local.p.app_subnet_ids
        security_groups  = [local.p.sg_ops_id]
        assign_public_ip = false
      }
    }

    retry_policy {
      maximum_retry_attempts = 2
    }
  }
}

# ---------------------------------------------------------------------------
# Release bookkeeping (read by ops/scripts: status, rollback, next deploy)
# ---------------------------------------------------------------------------
resource "aws_ssm_parameter" "release" {
  for_each = {
    current     = var.release_sha
    api-image   = var.api_image
    tools-image = var.tools_image
    # Lives and dies with the service stack: after a destroy the next deploy migrates again.
    schema = var.schema_version != "" ? var.schema_version : "unknown"
  }

  name  = "/conduit/${local.environment}/release/${each.key}"
  type  = "String"
  value = each.value
  tags  = { Purpose = "deploy-bookkeeping" }
}

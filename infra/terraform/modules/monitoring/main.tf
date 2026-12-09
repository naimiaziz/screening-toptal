# Observability: logs -> metrics -> dashboard -> alarms.
#
# Every tier already ships its logs to CloudWatch Logs (see foundation, database,
# edge, network). This module turns the structured application logs into
# metrics (latency percentiles, error rates, event-loop lag, slow queries),
# assembles one dashboard with *historical* graphs for every tier and defines
# the alarms that page the on-call.

locals {
  ns       = "Conduit/App"
  region   = var.region
  db_id    = var.db_identifier
  asg      = var.app_asg_name
  alb      = var.alb_arn_suffix
  tg       = var.target_group_arn_suffix
  app_logs = var.log_group_app
}

# ---------------------------------------------------------------------------
# Log-derived metrics (JSON access / runtime / slow-query lines from the API)
# ---------------------------------------------------------------------------
locals {
  metric_filters = {
    RequestCount        = { pattern = "{ $.type = \"access\" }", value = "1", unit = "Count" }
    Http4xxCount        = { pattern = "{ $.type = \"access\" && $.status >= 400 && $.status < 500 }", value = "1", unit = "Count" }
    Http5xxCount        = { pattern = "{ $.type = \"access\" && $.status >= 500 }", value = "1", unit = "Count" }
    AuthFailureCount    = { pattern = "{ $.type = \"access\" && ($.status = 401 || $.status = 403) }", value = "1", unit = "Count" }
    RequestDurationMs   = { pattern = "{ $.type = \"access\" }", value = "$.duration_ms", unit = "Milliseconds" }
    EventLoopLagP99Ms   = { pattern = "{ $.type = \"runtime\" }", value = "$.event_loop_lag_p99_ms", unit = "Milliseconds" }
    HeapUsedMb          = { pattern = "{ $.type = \"runtime\" }", value = "$.heap_used_mb", unit = "Megabytes" }
    RssMb               = { pattern = "{ $.type = \"runtime\" }", value = "$.rss_mb", unit = "Megabytes" }
    SlowQueryCount      = { pattern = "{ $.type = \"slow_query\" }", value = "1", unit = "Count" }
    SlowQueryDurationMs = { pattern = "{ $.type = \"slow_query\" }", value = "$.duration_ms", unit = "Milliseconds" }
    AppErrorCount       = { pattern = "{ $.level = \"error\" }", value = "1", unit = "Count" }
  }
}

resource "aws_cloudwatch_log_metric_filter" "app" {
  for_each       = local.metric_filters
  name           = "${var.name}-${each.key}"
  log_group_name = local.app_logs
  pattern        = each.value.pattern

  metric_transformation {
    name      = each.key
    namespace = local.ns
    value     = each.value.value
    unit      = each.value.unit
  }
}

# Latency per route *pattern* (low cardinality: ~20 routes) -> find the slow endpoint.
resource "aws_cloudwatch_log_metric_filter" "route_latency" {
  name           = "${var.name}-RequestDurationMsByRoute"
  log_group_name = local.app_logs
  pattern        = "{ $.type = \"access\" && $.route = \"*\" }"

  metric_transformation {
    name       = "RequestDurationMsByRoute"
    namespace  = local.ns
    value      = "$.duration_ms"
    unit       = "Milliseconds"
    dimensions = { Route = "$.route" }
  }
}

# ---------------------------------------------------------------------------
# Saved Logs Insights queries (one click from the console)
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_query_definition" "slow_routes" {
  name            = "${var.name}/slowest-routes-p95"
  log_group_names = [local.app_logs]
  query_string    = <<-EOT
    fields route, duration_ms
    | filter type = "access"
    | stats count(*) as requests, pct(duration_ms, 50) as p50, pct(duration_ms, 95) as p95, pct(duration_ms, 99) as p99 by route
    | sort p95 desc
    | limit 20
  EOT
}

resource "aws_cloudwatch_query_definition" "errors" {
  name            = "${var.name}/5xx-and-errors"
  log_group_names = [local.app_logs]
  query_string    = <<-EOT
    fields @timestamp, status, method, path, request_id, msg, error
    | filter (type = "access" and status >= 500) or level = "error"
    | sort @timestamp desc
    | limit 100
  EOT
}

resource "aws_cloudwatch_query_definition" "trace_request" {
  name            = "${var.name}/trace-request-id"
  log_group_names = [local.app_logs]
  query_string    = <<-EOT
    fields @timestamp, method, path, status, duration_ms, msg
    | filter request_id = "REPLACE-WITH-X-REQUEST-ID"
    | sort @timestamp asc
  EOT
}

resource "aws_cloudwatch_query_definition" "slow_queries" {
  name            = "${var.name}/slow-db-queries"
  log_group_names = [local.app_logs]
  query_string    = <<-EOT
    fields @timestamp, duration_ms, query
    | filter type = "slow_query"
    | sort duration_ms desc
    | limit 50
  EOT
}

resource "aws_cloudwatch_query_definition" "auth_failures" {
  name            = "${var.name}/auth-failures-by-path"
  log_group_names = [local.app_logs]
  query_string    = <<-EOT
    fields path, status
    | filter type = "access" and (status = 401 or status = 403)
    | stats count(*) as failures by path, status
    | sort failures desc
    | limit 30
  EOT
}

resource "aws_cloudwatch_query_definition" "ops_jobs" {
  name            = "${var.name}/backup-and-migration-runs"
  log_group_names = [var.log_group_ops]
  query_string    = <<-EOT
    fields @timestamp, @message
    | sort @timestamp desc
    | limit 200
  EOT
}

resource "aws_cloudwatch_query_definition" "waf_blocks" {
  name            = "${var.name}/waf-blocked-requests"
  log_group_names = [var.waf_log_group]
  query_string    = <<-EOT
    fields @timestamp, action, terminatingRuleId, httpRequest.clientIp, httpRequest.uri
    | filter action = "BLOCK"
    | stats count(*) as blocked by terminatingRuleId, httpRequest.clientIp
    | sort blocked desc
    | limit 30
  EOT
}

# ---------------------------------------------------------------------------
# Alarms
# ---------------------------------------------------------------------------
locals {
  alarm_actions = [var.alerts_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_hosts" {
  alarm_name          = "${var.name}-unhealthy-hosts"
  alarm_description   = "At least one app target is failing ALB health checks"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { LoadBalancer = local.alb, TargetGroup = local.tg }
}

resource "aws_cloudwatch_metric_alarm" "capacity_low" {
  alarm_name          = "${var.name}-in-service-below-minimum"
  alarm_description   = "Fewer in-service app instances than the ASG minimum"
  namespace           = "AWS/AutoScaling"
  metric_name         = "GroupInServiceInstances"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 5
  threshold           = var.app_min_size
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { AutoScalingGroupName = local.asg }
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${var.name}-app-cpu-high"
  alarm_description   = "Average app CPU > 80% for 15 minutes (scaling is not keeping up or is capped)"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { AutoScalingGroupName = local.asg }
}

resource "aws_cloudwatch_metric_alarm" "memory_high" {
  alarm_name          = "${var.name}-app-memory-high"
  alarm_description   = "Memory used > 85% on the app fleet"
  namespace           = "CWAgent"
  metric_name         = "mem_used_percent"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = 85
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { AutoScalingGroupName = local.asg }
}

resource "aws_cloudwatch_metric_alarm" "disk_high" {
  alarm_name          = "${var.name}-app-disk-high"
  alarm_description   = "Root volume > 80% used on the app fleet"
  namespace           = "CWAgent"
  metric_name         = "disk_used_percent"
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { AutoScalingGroupName = local.asg }
}

resource "aws_cloudwatch_metric_alarm" "event_loop_lag" {
  alarm_name          = "${var.name}-node-event-loop-lag"
  alarm_description   = "Node.js event loop p99 lag > 200 ms: the process (not the DB) is the bottleneck"
  namespace           = local.ns
  metric_name         = "EventLoopLagP99Ms"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  threshold           = 200
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  depends_on          = [aws_cloudwatch_log_metric_filter.app]
}

resource "aws_cloudwatch_metric_alarm" "slow_queries" {
  alarm_name          = "${var.name}-slow-queries"
  alarm_description   = "More than 20 slow (>= SLOW_QUERY_MS) queries in 5 minutes"
  namespace           = local.ns
  metric_name         = "SlowQueryCount"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 20
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  depends_on          = [aws_cloudwatch_log_metric_filter.app]
}

# Learned baseline: p95 latency leaves its normal band (catches regressions that
# no fixed threshold anticipates, e.g. a missing index after a release).
resource "aws_cloudwatch_metric_alarm" "latency_anomaly" {
  alarm_name          = "${var.name}-api-latency-anomaly"
  alarm_description   = "API p95 latency is above its learned band"
  comparison_operator = "GreaterThanUpperThreshold"
  evaluation_periods  = 5
  datapoints_to_alarm = 4
  threshold_metric_id = "band"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions

  metric_query {
    id          = "band"
    expression  = "ANOMALY_DETECTION_BAND(p95, 3)"
    label       = "p95 expected band"
    return_data = true
  }
  metric_query {
    id          = "p95"
    return_data = true
    metric {
      namespace   = local.ns
      metric_name = "RequestDurationMs"
      period      = 300
      stat        = "p95"
    }
  }
  depends_on = [aws_cloudwatch_log_metric_filter.app]
}

resource "aws_cloudwatch_metric_alarm" "rds_cpu" {
  alarm_name          = "${var.name}-rds-cpu-high"
  alarm_description   = "RDS CPU > 80%"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { DBInstanceIdentifier = local.db_id }
}

resource "aws_cloudwatch_metric_alarm" "rds_storage" {
  alarm_name          = "${var.name}-rds-free-storage-low"
  alarm_description   = "RDS free storage below ${var.rds_free_storage_alarm_gb} GiB"
  namespace           = "AWS/RDS"
  metric_name         = "FreeStorageSpace"
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.rds_free_storage_alarm_gb * 1073741824
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { DBInstanceIdentifier = local.db_id }
}

resource "aws_cloudwatch_metric_alarm" "rds_memory" {
  alarm_name          = "${var.name}-rds-freeable-memory-low"
  alarm_description   = "RDS freeable memory below 128 MiB"
  namespace           = "AWS/RDS"
  metric_name         = "FreeableMemory"
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 3
  threshold           = 134217728
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { DBInstanceIdentifier = local.db_id }
}

resource "aws_cloudwatch_metric_alarm" "rds_connections" {
  alarm_name          = "${var.name}-rds-connections-high"
  alarm_description   = "RDS connections above ${var.rds_connections_alarm}"
  namespace           = "AWS/RDS"
  metric_name         = "DatabaseConnections"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 5
  threshold           = var.rds_connections_alarm
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { DBInstanceIdentifier = local.db_id }
}

resource "aws_cloudwatch_metric_alarm" "rds_latency" {
  for_each            = toset(["ReadLatency", "WriteLatency"])
  alarm_name          = "${var.name}-rds-${lower(each.key)}-high"
  alarm_description   = "RDS ${each.key} > 20 ms"
  namespace           = "AWS/RDS"
  metric_name         = each.key
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = 0.02
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { DBInstanceIdentifier = local.db_id }
}

# Backups: absence of data is the failure signal.
resource "aws_cloudwatch_metric_alarm" "backup_missed" {
  alarm_name          = "${var.name}-daily-dump-missed"
  alarm_description   = "No successful logical database dump in the last 24h"
  namespace           = "Conduit/Backup"
  metric_name         = "DumpSuccess"
  statistic           = "Sum"
  period              = 86400
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { Environment = var.environment }
}

resource "aws_cloudwatch_metric_alarm" "restore_verify_missed" {
  alarm_name          = "${var.name}-restore-verification-missed"
  alarm_description   = "No successful restore verification in the last 8 days"
  namespace           = "Conduit/Backup"
  metric_name         = "RestoreVerified"
  statistic           = "Sum"
  period              = 86400
  evaluation_periods  = 8
  datapoints_to_alarm = 8
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
  dimensions          = { Environment = var.environment }
}

# ---------------------------------------------------------------------------
# Dashboard
# ---------------------------------------------------------------------------
locals {
  dashboard_widgets = [
    {
      type = "text", x = 0, y = 0, width = 24, height = 2
      properties = {
        markdown = "# ${var.name}\nTraffic -> latency -> fleet -> Node process -> database -> edge -> backups -> pipeline. All graphs keep history (CloudWatch retains 15 months); use the time picker to compare releases. Saved Logs Insights queries are prefixed `${var.name}/`."
      }
    },
    # --- traffic & errors ---------------------------------------------------
    {
      type = "metric", x = 0, y = 2, width = 12, height = 6
      properties = {
        title = "Traffic and errors (ALB)", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", local.alb, { stat = "Sum", label = "requests" }],
          [".", "HTTPCode_Target_4XX_Count", ".", ".", { stat = "Sum", label = "4xx" }],
          [".", "HTTPCode_Target_5XX_Count", ".", ".", { stat = "Sum", label = "5xx", color = "#d62728" }],
          [".", "HTTPCode_ELB_5XX_Count", ".", ".", { stat = "Sum", label = "ELB 5xx", color = "#8c564b" }],
        ]
      }
    },
    {
      type = "metric", x = 12, y = 2, width = 12, height = 6
      properties = {
        title = "Latency - ALB target response time", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", local.alb, { stat = "p50", label = "p50" }],
          ["...", { stat = "p95", label = "p95" }],
          ["...", { stat = "p99", label = "p99" }],
        ]
      }
    },
    {
      type = "metric", x = 0, y = 8, width = 12, height = 6
      properties = {
        title = "Latency - API handler duration from app logs (ms)", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          [local.ns, "RequestDurationMs", { stat = "p50", label = "p50" }],
          ["...", { stat = "p95", label = "p95" }],
          ["...", { stat = "p99", label = "p99" }],
          ["...", { stat = "Maximum", label = "max" }],
        ]
      }
    },
    {
      type = "log", x = 12, y = 8, width = 12, height = 6
      properties = {
        title = "Slowest routes (p95, last period)", region = local.region, view = "table"
        query = "SOURCE '${local.app_logs}' | fields route, duration_ms | filter type = \"access\" | stats count(*) as requests, pct(duration_ms, 50) as p50, pct(duration_ms, 95) as p95, pct(duration_ms, 99) as p99 by route | sort p95 desc | limit 15"
      }
    },
    # --- fleet -----------------------------------------------------------------
    {
      type = "metric", x = 0, y = 14, width = 8, height = 6
      properties = {
        title = "App fleet - instances", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/AutoScaling", "GroupInServiceInstances", "AutoScalingGroupName", local.asg, { stat = "Average", label = "in service" }],
          [".", "GroupDesiredCapacity", ".", ".", { stat = "Average", label = "desired" }],
          [".", "GroupMaxSize", ".", ".", { stat = "Average", label = "max" }],
          ["AWS/ApplicationELB", "HealthyHostCount", "LoadBalancer", local.alb, "TargetGroup", local.tg, { stat = "Average", label = "healthy targets" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 14, width = 8, height = 6
      properties = {
        title = "App fleet - CPU / memory / disk (%)", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", local.asg, { stat = "Average", label = "CPU" }],
          ["CWAgent", "mem_used_percent", "AutoScalingGroupName", local.asg, { stat = "Average", label = "memory" }],
          ["CWAgent", "disk_used_percent", "AutoScalingGroupName", local.asg, { stat = "Maximum", label = "disk (max)" }],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 14, width = 8, height = 6
      properties = {
        title = "Node.js process", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          [local.ns, "EventLoopLagP99Ms", { stat = "Maximum", label = "event loop lag p99 (ms)" }],
          [local.ns, "HeapUsedMb", { stat = "Average", label = "heap used (MB)", yAxis = "right" }],
          [local.ns, "RssMb", { stat = "Average", label = "RSS (MB)", yAxis = "right" }],
        ]
      }
    },
    # --- database ----------------------------------------------------------------
    {
      type = "metric", x = 0, y = 20, width = 8, height = 6
      properties = {
        title = "RDS - CPU and DB load", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", local.db_id, { stat = "Average", label = "CPU %" }],
          [".", "DBLoad", ".", ".", { stat = "Average", label = "DB load (avg active sessions)", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 20, width = 8, height = 6
      properties = {
        title = "RDS - connections and memory", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", local.db_id, { stat = "Maximum", label = "connections" }],
          [".", "FreeableMemory", ".", ".", { stat = "Minimum", label = "freeable memory (B)", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 20, width = 8, height = 6
      properties = {
        title = "RDS - I/O latency and queue", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/RDS", "ReadLatency", "DBInstanceIdentifier", local.db_id, { stat = "Average", label = "read latency (s)" }],
          [".", "WriteLatency", ".", ".", { stat = "Average", label = "write latency (s)" }],
          [".", "DiskQueueDepth", ".", ".", { stat = "Average", label = "disk queue", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 0, y = 26, width = 8, height = 6
      properties = {
        title = "RDS - IOPS and storage", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          ["AWS/RDS", "ReadIOPS", "DBInstanceIdentifier", local.db_id, { stat = "Average" }],
          [".", "WriteIOPS", ".", ".", { stat = "Average" }],
          [".", "FreeStorageSpace", ".", ".", { stat = "Minimum", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 26, width = 8, height = 6
      properties = {
        title = "Slow queries (app side)", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          [local.ns, "SlowQueryCount", { stat = "Sum", label = "count" }],
          [local.ns, "SlowQueryDurationMs", { stat = "p95", label = "p95 duration (ms)", yAxis = "right" }],
        ]
      }
    },
    {
      type = "log", x = 16, y = 26, width = 8, height = 6
      properties = {
        title = "Slowest queries", region = local.region, view = "table"
        query = "SOURCE '${local.app_logs}' | fields @timestamp, duration_ms, query | filter type = \"slow_query\" | sort duration_ms desc | limit 10"
      }
    },
    # --- edge --------------------------------------------------------------------
    {
      type = "metric", x = 0, y = 32, width = 8, height = 6
      properties = {
        title = "CloudFront - requests and error rate", region = "us-east-1", view = "timeSeries", stacked = false, period = 300
        metrics = [
          ["AWS/CloudFront", "Requests", "DistributionId", var.cloudfront_distribution_id, "Region", "Global", { stat = "Sum" }],
          [".", "5xxErrorRate", ".", ".", ".", ".", { stat = "Average", yAxis = "right" }],
          [".", "4xxErrorRate", ".", ".", ".", ".", { stat = "Average", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 32, width = 8, height = 6
      properties = {
        title = "WAF - allowed vs blocked", region = "us-east-1", view = "timeSeries", stacked = false, period = 300
        metrics = [
          ["AWS/WAFV2", "AllowedRequests", "WebACL", var.waf_web_acl_name, "Rule", "ALL", { stat = "Sum" }],
          [".", "BlockedRequests", ".", ".", ".", ".", { stat = "Sum", color = "#d62728" }],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 32, width = 8, height = 6
      properties = {
        title = "Auth failures and app errors", region = local.region, view = "timeSeries", stacked = false, period = 60
        metrics = [
          [local.ns, "AuthFailureCount", { stat = "Sum", label = "401/403" }],
          [local.ns, "AppErrorCount", { stat = "Sum", label = "error logs", color = "#d62728" }],
        ]
      }
    },
    # --- backups & pipeline -----------------------------------------------------
    {
      type = "metric", x = 0, y = 38, width = 8, height = 6
      properties = {
        title = "Backups - daily dump and restore verification", region = local.region, view = "timeSeries", stacked = false, period = 86400
        metrics = [
          ["Conduit/Backup", "DumpSuccess", "Environment", var.environment, { stat = "Sum", label = "dump ok" }],
          [".", "RestoreVerified", ".", ".", { stat = "Sum", label = "restore verified" }],
          [".", "DumpSizeBytes", ".", ".", { stat = "Maximum", label = "dump size (B)", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 38, width = 8, height = 6
      properties = {
        title = "Load-test p95 per release (pipeline performance gate)", region = local.region, view = "timeSeries", stacked = false, period = 3600
        metrics = [
          ["Conduit/Perf", "LoadTestP95Ms", "Environment", var.environment, { stat = "Maximum", label = "p95 (ms)" }],
          [".", "LoadTestErrorRatePct", ".", ".", { stat = "Maximum", label = "error rate %", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 38, width = 8, height = 6
      properties = {
        title = "Deployments (correlate with latency/error changes)", region = local.region, view = "bar", stacked = false, period = 3600
        metrics = [
          ["Conduit/Deploy", "Deployments", "Environment", var.environment, { stat = "Sum" }],
          [".", "Rollbacks", ".", ".", { stat = "Sum", color = "#d62728" }],
        ]
      }
    },
  ]
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = var.name
  dashboard_body = jsonencode({ widgets = local.dashboard_widgets })
}

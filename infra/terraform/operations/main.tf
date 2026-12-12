# LAYER 6/6 - OPERATIONS: metric filters, alarms, dashboard, saved Logs Insights queries.
#
# Layers are applied in order and each reads the outputs of the ones below it:
#   foundation -> network -> database -> cluster -> entrypoint -> operations -> service
# Workspace = environment (staging | production); settings from ./config/*.yaml.

module "env" {
  source = "../modules/env"

  stack              = "operations"
  region_override    = var.region
  dr_region_override = var.dr_region
}

data "aws_caller_identity" "current" {}

# Outputs of the lower layers this one builds on.
module "upstream" {
  source = "../modules/upstream"

  bucket      = "conduit-tfstate-${data.aws_caller_identity.current.account_id}"
  region      = module.env.region
  environment = module.env.environment
  layers      = ["foundation", "database", "cluster", "entrypoint"]
}

locals {
  environment = module.env.environment
  cfg         = module.env.cfg
  name        = module.env.name
  up          = module.upstream.outputs
  foundation  = local.up.foundation.foundation
  database    = local.up.database.database
  compute     = local.up.cluster.compute
  edge        = local.up.entrypoint.edge
}

module "monitoring" {
  source = "../modules/monitoring"

  name                       = local.name
  environment                = local.environment
  region                     = module.env.region
  alerts_topic_arn           = local.foundation.alerts_topic_arn
  log_group_app              = local.foundation.log_group_app
  log_group_ops              = local.foundation.log_group_ops
  waf_log_group              = local.edge.waf_log_group
  alb_arn_suffix             = local.compute.alb_arn_suffix
  target_group_arn_suffix    = local.compute.target_group_arn_suffix
  ecs_cluster_name           = local.compute.cluster_name
  ecs_service_name           = local.compute.service_name
  api_min_tasks              = local.up.cluster.settings.api_min_tasks
  container_insights         = local.up.cluster.settings.container_insights
  db_identifier              = local.database.identifier
  cloudfront_distribution_id = local.edge.distribution_id
  waf_web_acl_name           = local.edge.waf_web_acl_name
  rds_connections_alarm      = local.cfg.db_connections_alarm
  rds_memory_alarm_mib       = local.cfg.db_memory_alarm_mib
}

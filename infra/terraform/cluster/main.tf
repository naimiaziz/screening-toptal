# LAYER 4/6 - CLUSTER: ALB, ECS cluster, task IAM roles, JWT secret, ECS events, deploy guard alarms.
#
# Layers are applied in order and each reads the outputs of the ones below it:
#   foundation -> network -> database -> cluster -> entrypoint -> operations -> service
# Workspace = environment (staging | production); settings from ./config/*.yaml.

module "env" {
  source = "../modules/env"

  stack              = "cluster"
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
  layers      = ["foundation", "network", "database"]
}

locals {
  environment = module.env.environment
  cfg         = module.env.cfg
  name        = module.env.name
  up          = module.upstream.outputs
  foundation  = local.up.foundation.foundation
  network     = local.up.network.network
  database    = local.up.database.database
  backup      = local.up.database.backup
  domain      = local.up.foundation.domain
}

# Shared secret between CloudFront (entrypoint layer, adds it as a header) and the ALB
# listener rule (this layer, only forwards requests that carry it).
resource "random_password" "origin_verify" {
  length  = 48
  special = false
}

module "compute" {
  source = "../modules/compute"

  name                 = local.name
  environment          = local.environment
  vpc_id               = local.network.vpc_id
  public_subnet_ids    = local.network.public_subnet_ids
  app_subnet_ids       = local.network.app_subnet_ids
  sg_alb_id            = local.network.sg_alb_id
  sg_app_id            = local.network.sg_app_id
  sg_ops_id            = local.network.sg_ops_id
  api_cpu              = local.cfg.api_cpu
  api_memory           = local.cfg.api_memory
  api_min_tasks        = local.cfg.api_min_tasks
  api_max_tasks        = local.cfg.api_max_tasks
  use_fargate_spot     = local.cfg.use_fargate_spot
  cpu_architecture     = local.cfg.cpu_architecture
  enable_exec          = local.cfg.enable_exec
  container_insights   = local.cfg.container_insights
  kms_key_arn          = local.foundation.kms_key_arn
  logs_bucket          = local.foundation.logs_bucket
  log_group_app        = local.foundation.log_group_app
  log_group_ops        = local.foundation.log_group_ops
  log_retention_days   = local.cfg.log_retention_days
  alerts_topic_arn     = local.foundation.alerts_topic_arn
  db_app_secret_arn    = local.database.app_secret_arn
  db_master_secret_arn = local.database.master_secret_arn
  dumps_bucket         = local.backup.dumps_bucket
  origin_fqdn          = local.domain.origin_fqdn
  route53_zone_id      = local.domain.zone_id
  origin_verify_secret = random_password.origin_verify.result
  cors_origin          = local.domain.cors_origin
  deletion_protection  = !local.cfg.ephemeral
  secret_recovery_days = local.cfg.ephemeral ? 0 : 7
}

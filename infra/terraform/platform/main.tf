# One configuration for every environment. Select it with a workspace:
#   tofu workspace select -or-create staging      (reads config/staging.yml)
#   tofu workspace select -or-create production   (reads config/prod.yml)
locals {
  env_files   = { staging = "staging.yml", production = "prod.yml" }
  environment = terraform.workspace
  env_file    = lookup(local.env_files, local.environment, "workspace-must-be-staging-or-production.yml")

  cfg = merge(
    yamldecode(file("${path.module}/../config/common.yaml")),
    yamldecode(file("${path.module}/../config/${local.env_file}")),
  )

  region    = var.region != "" ? var.region : local.cfg.region
  dr_region = coalesce(var.dr_region, local.cfg.dr_region, local.region)
}

module "platform" {
  source = "../modules/platform"
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
    aws.dr        = aws.dr
  }

  environment    = local.environment
  region         = local.region
  backup_dr_copy = local.cfg.enable_dr_copy

  domain_name     = local.cfg.domain_name
  route53_zone_id = local.cfg.route53_zone_id
  alert_email     = local.cfg.alert_email

  vpc_cidr                   = local.cfg.vpc_cidr
  az_count                   = local.cfg.az_count
  single_nat_gateway         = local.cfg.single_nat_gateway
  enable_interface_endpoints = local.cfg.enable_interface_endpoints
  cloudfront_price_class     = local.cfg.cloudfront_price_class

  api_cpu            = local.cfg.api_cpu
  api_memory         = local.cfg.api_memory
  api_min_tasks      = local.cfg.api_min_tasks
  api_max_tasks      = local.cfg.api_max_tasks
  use_fargate_spot   = local.cfg.use_fargate_spot
  cpu_architecture   = local.cfg.cpu_architecture
  enable_exec        = local.cfg.enable_exec
  container_insights = local.cfg.container_insights

  db_instance_class                      = local.cfg.db_instance_class
  db_multi_az                            = local.cfg.db_multi_az
  db_allocated_storage_gb                = local.cfg.db_allocated_storage_gb
  db_max_allocated_storage_gb            = local.cfg.db_max_allocated_storage_gb
  db_backup_retention_days               = local.cfg.db_backup_retention_days
  db_performance_insights_retention_days = local.cfg.db_performance_insights_retention_days
  db_connections_alarm                   = local.cfg.db_connections_alarm

  backup_daily_retention_days   = local.cfg.backup_daily_retention_days
  backup_monthly_retention_days = local.cfg.backup_monthly_retention_days
  backup_vault_lock             = local.cfg.backup_vault_lock

  log_retention_days        = local.cfg.log_retention_days
  access_log_retention_days = local.cfg.access_log_retention_days

  waf_rate_limit_per_5min      = local.cfg.waf_rate_limit_per_5min
  waf_auth_rate_limit_per_5min = local.cfg.waf_auth_rate_limit_per_5min

  ephemeral = local.cfg.ephemeral
}

# One composition used by both environments. Environments differ only in
# *sizing and safety knobs* (see envs/*/main.tf), never in topology, so staging
# is a faithful rehearsal of production.

locals {
  name = "conduit-${var.environment}"

  has_domain  = var.domain_name != ""
  origin_fqdn = local.has_domain ? "origin.${var.domain_name}" : ""
  cors_origin = local.has_domain ? "https://${var.domain_name}" : ""
}

resource "random_password" "origin_verify" {
  length  = 48
  special = false
}

module "foundation" {
  source = "../foundation"

  name                      = local.name
  environment               = var.environment
  log_retention_days        = var.log_retention_days
  access_log_retention_days = var.access_log_retention_days
  alert_email               = var.alert_email
  force_destroy             = var.ephemeral
}

module "network" {
  source = "../network"

  name                       = local.name
  environment                = var.environment
  cidr_block                 = var.vpc_cidr
  az_count                   = var.az_count
  single_nat_gateway         = var.single_nat_gateway
  enable_interface_endpoints = var.enable_interface_endpoints
  alb_listener_port          = local.has_domain ? 443 : 80
  kms_key_arn                = module.foundation.kms_key_arn
  flow_log_retention_days    = var.log_retention_days
}

module "database" {
  source = "../database"

  name                                = local.name
  environment                         = var.environment
  data_subnet_ids                     = module.network.data_subnet_ids
  security_group_id                   = module.network.sg_db_id
  kms_key_arn                         = module.foundation.kms_key_arn
  instance_class                      = var.db_instance_class
  allocated_storage_gb                = var.db_allocated_storage_gb
  max_allocated_storage_gb            = var.db_max_allocated_storage_gb
  multi_az                            = var.db_multi_az
  backup_retention_days               = var.db_backup_retention_days
  deletion_protection                 = !var.ephemeral
  skip_final_snapshot                 = var.ephemeral
  apply_immediately                   = var.ephemeral
  performance_insights_retention_days = var.db_performance_insights_retention_days
  log_retention_days                  = var.log_retention_days
  secret_recovery_days                = var.ephemeral ? 0 : 7
}

module "backup" {
  source = "../backup"
  providers = {
    aws    = aws
    aws.dr = aws.dr
  }

  name                   = local.name
  db_arn                 = module.database.arn
  kms_key_arn            = module.foundation.kms_key_arn
  alerts_topic_arn       = module.foundation.alerts_topic_arn
  daily_retention_days   = var.backup_daily_retention_days
  monthly_retention_days = var.backup_monthly_retention_days
  enable_vault_lock      = var.backup_vault_lock
  enable_dr_copy         = var.backup_dr_copy
  force_destroy          = var.ephemeral
}

module "compute" {
  source = "../compute"

  name                 = local.name
  environment          = var.environment
  vpc_id               = module.network.vpc_id
  public_subnet_ids    = module.network.public_subnet_ids
  app_subnet_ids       = module.network.app_subnet_ids
  sg_alb_id            = module.network.sg_alb_id
  sg_app_id            = module.network.sg_app_id
  sg_ops_id            = module.network.sg_ops_id
  ami_id               = var.ami_id
  release_sha          = var.release_sha
  app_instance_type    = var.app_instance_type
  app_min_size         = var.app_min_size
  app_max_size         = var.app_max_size
  app_desired_size     = var.app_desired_size
  kms_key_arn          = module.foundation.kms_key_arn
  logs_bucket          = module.foundation.logs_bucket
  log_group_app        = module.foundation.log_group_app
  log_group_system     = module.foundation.log_group_system
  log_group_ops        = module.foundation.log_group_ops
  log_group_arns       = module.foundation.log_group_arns
  alerts_topic_arn     = module.foundation.alerts_topic_arn
  db_app_secret_arn    = module.database.app_secret_arn
  db_master_secret_arn = module.database.master_secret_arn
  dumps_bucket         = module.backup.dumps_bucket
  artifacts_bucket     = var.artifacts_bucket
  origin_fqdn          = local.origin_fqdn
  route53_zone_id      = var.route53_zone_id
  origin_verify_secret = random_password.origin_verify.result
  cors_origin          = local.cors_origin
  deletion_protection  = !var.ephemeral
  secret_recovery_days = var.ephemeral ? 0 : 7
}

module "edge" {
  source = "../edge"
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  name                 = local.name
  environment          = var.environment
  domain_name          = var.domain_name
  route53_zone_id      = var.route53_zone_id
  api_origin_domain    = module.compute.origin_domain
  api_origin_tls       = module.compute.tls_enabled
  origin_verify_secret = random_password.origin_verify.result
  price_class          = var.cloudfront_price_class
  log_retention_days   = var.log_retention_days
  force_destroy        = var.ephemeral

  rate_limit_per_5min      = var.waf_rate_limit_per_5min
  auth_rate_limit_per_5min = var.waf_auth_rate_limit_per_5min
}

module "monitoring" {
  source = "../monitoring"

  name                       = local.name
  environment                = var.environment
  region                     = var.region
  alerts_topic_arn           = module.foundation.alerts_topic_arn
  log_group_app              = module.foundation.log_group_app
  log_group_ops              = module.foundation.log_group_ops
  waf_log_group              = module.edge.waf_log_group
  alb_arn_suffix             = module.compute.alb_arn_suffix
  target_group_arn_suffix    = module.compute.target_group_arn_suffix
  app_asg_name               = module.compute.app_asg_name
  app_min_size               = var.app_min_size
  db_identifier              = module.database.identifier
  cloudfront_distribution_id = module.edge.distribution_id
  waf_web_acl_name           = module.edge.waf_web_acl_name
  rds_connections_alarm      = var.db_connections_alarm
}

# --- release bookkeeping used by ops/scripts/deploy and runtime scripts ------
resource "aws_ssm_parameter" "release_current" {
  name  = "/conduit/${var.environment}/release/current"
  type  = "String"
  value = var.release_sha
  tags  = { Purpose = "deploy-bookkeeping" }
}

resource "aws_ssm_parameter" "ami_current" {
  name  = "/conduit/${var.environment}/release/ami"
  type  = "String"
  value = var.ami_id
  tags  = { Purpose = "deploy-bookkeeping" }
}

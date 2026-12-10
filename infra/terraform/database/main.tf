# LAYER 3/6 - DATABASE: RDS PostgreSQL + app DB secret, AWS Backup plan/vault, pg_dump bucket.
#
# Layers are applied in order and each reads the outputs of the ones below it:
#   foundation -> network -> database -> cluster -> entrypoint -> operations -> service
# Workspace = environment (staging | production); settings from ./config/*.yaml.

module "env" {
  source = "../modules/env"

  stack              = "database"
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
  layers      = ["foundation", "network"]
}

locals {
  environment = module.env.environment
  cfg         = module.env.cfg
  name        = module.env.name
  up          = module.upstream.outputs
  foundation  = local.up.foundation.foundation
  network     = local.up.network.network
}

module "database" {
  source = "../modules/database"

  name                                = local.name
  environment                         = local.environment
  data_subnet_ids                     = local.network.data_subnet_ids
  security_group_id                   = local.network.sg_db_id
  kms_key_arn                         = local.foundation.kms_key_arn
  instance_class                      = local.cfg.db_instance_class
  allocated_storage_gb                = local.cfg.db_allocated_storage_gb
  max_allocated_storage_gb            = local.cfg.db_max_allocated_storage_gb
  multi_az                            = local.cfg.db_multi_az
  backup_retention_days               = local.cfg.db_backup_retention_days
  deletion_protection                 = !local.cfg.ephemeral
  skip_final_snapshot                 = local.cfg.ephemeral
  apply_immediately                   = local.cfg.ephemeral
  performance_insights_retention_days = local.cfg.db_performance_insights_retention_days
  log_retention_days                  = local.cfg.log_retention_days
  secret_recovery_days                = local.cfg.ephemeral ? 0 : 7
}

# Data protection lives with the data: AWS Backup of the instance + the pg_dump bucket.
module "backup" {
  source = "../modules/backup"
  providers = {
    aws    = aws
    aws.dr = aws.dr
  }

  name                   = local.name
  db_arn                 = module.database.arn
  kms_key_arn            = local.foundation.kms_key_arn
  alerts_topic_arn       = local.foundation.alerts_topic_arn
  daily_retention_days   = local.cfg.backup_daily_retention_days
  monthly_retention_days = local.cfg.backup_monthly_retention_days
  enable_vault_lock      = local.cfg.backup_vault_lock
  enable_dr_copy         = local.cfg.enable_dr_copy
  force_destroy          = local.cfg.ephemeral
}

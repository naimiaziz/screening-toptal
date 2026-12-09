# PRODUCTION: Multi-AZ, a NAT gateway per AZ, interface endpoints, deletion
# protection, 35-day PITR, 1-year monthly backups copied to a second region.

module "platform" {
  source = "../../modules/platform"
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
    aws.dr        = aws.dr
  }

  environment      = var.environment
  region           = var.region
  ami_id           = var.ami_id
  release_sha      = var.release_sha
  artifacts_bucket = var.artifacts_bucket
  backup_dr_copy   = var.enable_dr_copy

  domain_name     = var.domain_name
  route53_zone_id = var.route53_zone_id
  alert_email     = var.alert_email

  vpc_cidr                   = "10.10.0.0/16"
  az_count                   = 3
  single_nat_gateway         = false
  enable_interface_endpoints = true
  cloudfront_price_class     = "PriceClass_All"

  app_instance_type = "m6i.large"
  app_min_size      = var.first_deploy ? 0 : 3 # one per AZ: losing an AZ keeps >= 2 nodes serving
  app_max_size      = 12
  app_desired_size  = var.first_deploy ? 0 : 3

  db_instance_class                      = "db.m6g.large"
  db_multi_az                            = true
  db_allocated_storage_gb                = 100
  db_max_allocated_storage_gb            = 1000
  db_backup_retention_days               = 35
  db_performance_insights_retention_days = 31
  db_connections_alarm                   = 400

  backup_daily_retention_days   = 35
  backup_monthly_retention_days = 365
  backup_vault_lock             = true

  log_retention_days        = 90
  access_log_retention_days = 400

  waf_rate_limit_per_5min      = 6000 # ~20 req/s per IP
  waf_auth_rate_limit_per_5min = 100  # login / register brute-force brake

  ephemeral = false
}

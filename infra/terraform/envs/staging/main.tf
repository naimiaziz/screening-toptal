# STAGING: same topology as production, smaller and cheaper, fully disposable.
# Every release is deployed here first and must pass the API suite, the shared
# Playwright e2e suite and the k6 performance gate before production is offered.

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

  vpc_cidr           = "10.20.0.0/16"
  az_count           = 2
  single_nat_gateway = true # one NAT is enough for a rehearsal environment

  # Fixed capacity => repeatable load-test numbers. Two nodes also exercise the
  # same rolling (100% healthy, launch-before-terminate) deployment as production.
  app_instance_type = "t3.small"
  app_min_size      = var.first_deploy ? 0 : 2
  app_max_size      = 3
  app_desired_size  = var.first_deploy ? 0 : 2

  db_instance_class                      = "db.t4g.micro"
  db_multi_az                            = false
  db_allocated_storage_gb                = 20
  db_max_allocated_storage_gb            = 50
  db_backup_retention_days               = 7
  db_performance_insights_retention_days = 7
  db_connections_alarm                   = 60

  backup_daily_retention_days   = 7
  backup_monthly_retention_days = 90

  log_retention_days        = 30
  access_log_retention_days = 60

  # The pipeline's load test and e2e suite all originate from one CI IP, so the
  # per-IP limits are raised here (the rules still exist and are still exercised).
  waf_rate_limit_per_5min      = 200000
  waf_auth_rate_limit_per_5min = 5000

  ephemeral = true
}

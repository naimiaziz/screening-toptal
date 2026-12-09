# LAYER 1/6 - FOUNDATION: KMS key, alert topic (SNS), application/ops log groups, logs bucket.
#
# Layers are applied in order and each reads the outputs of the ones below it:
#   foundation -> network -> database -> cluster -> entrypoint -> operations -> service
# Workspace = environment (staging | production); settings from ./config/*.yaml.

module "env" {
  source = "../modules/env"

  stack              = "foundation"
  region_override    = var.region
  dr_region_override = var.dr_region
}

locals {
  environment = module.env.environment
  cfg         = module.env.cfg
  name        = module.env.name

  # Exported to network (ALB listener port), cluster (TLS origin, CORS) and entrypoint (CloudFront).
  has_domain = local.cfg.domain_name != ""
  domain = {
    name        = local.cfg.domain_name
    zone_id     = local.cfg.route53_zone_id
    has_domain  = local.has_domain
    origin_fqdn = local.has_domain ? "origin.${local.cfg.domain_name}" : ""
    cors_origin = local.has_domain ? "https://${local.cfg.domain_name}" : ""
  }
}

module "foundation" {
  source = "../modules/foundation"

  name                      = local.name
  environment               = local.environment
  log_retention_days        = local.cfg.log_retention_days
  access_log_retention_days = local.cfg.access_log_retention_days
  alert_email               = local.cfg.alert_email
  force_destroy             = local.cfg.ephemeral
}

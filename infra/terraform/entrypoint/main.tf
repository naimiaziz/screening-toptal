# LAYER 5/6 - ENTRYPOINT: CloudFront, WAF, private S3 bucket of the SPA.
#
# Layers are applied in order and each reads the outputs of the ones below it:
#   foundation -> network -> database -> cluster -> entrypoint -> operations -> service
# Workspace = environment (staging | production); settings from ./config/*.yaml.

module "env" {
  source = "../modules/env"

  stack              = "entrypoint"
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
  layers      = ["foundation", "cluster"]
}

locals {
  environment = module.env.environment
  cfg         = module.env.cfg
  name        = module.env.name
  up          = module.upstream.outputs
  compute     = local.up.cluster.compute
  domain      = local.up.foundation.domain
}

module "edge" {
  source = "../modules/edge"
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  name                     = local.name
  environment              = local.environment
  domain_name              = local.domain.name
  route53_zone_id          = local.domain.zone_id
  api_origin_domain        = local.compute.origin_domain
  api_origin_tls           = local.compute.tls_enabled
  origin_verify_secret     = local.up.cluster.origin_verify
  price_class              = local.cfg.cloudfront_price_class
  log_retention_days       = local.cfg.log_retention_days
  force_destroy            = local.cfg.ephemeral
  rate_limit_per_5min      = local.cfg.waf_rate_limit_per_5min
  auth_rate_limit_per_5min = local.cfg.waf_auth_rate_limit_per_5min
}

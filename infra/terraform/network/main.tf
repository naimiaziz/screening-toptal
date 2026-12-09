# LAYER 2/6 - NETWORK: VPC, subnets, NAT, VPC endpoints, security groups, flow logs.
#
# Layers are applied in order and each reads the outputs of the ones below it:
#   foundation -> network -> database -> cluster -> entrypoint -> operations -> service
# Workspace = environment (staging | production); settings from ./config/*.yaml.

module "env" {
  source = "../modules/env"

  stack              = "network"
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
  layers      = ["foundation"]
}

locals {
  environment = module.env.environment
  cfg         = module.env.cfg
  name        = module.env.name
  up          = module.upstream.outputs
  foundation  = local.up.foundation.foundation
}

module "network" {
  source = "../modules/network"

  name                       = local.name
  environment                = local.environment
  cidr_block                 = local.cfg.vpc_cidr
  az_count                   = local.cfg.az_count
  single_nat_gateway         = local.cfg.single_nat_gateway
  enable_interface_endpoints = local.cfg.enable_interface_endpoints
  alb_listener_port          = local.up.foundation.domain.has_domain ? 443 : 80
  kms_key_arn                = local.foundation.kms_key_arn
  flow_log_retention_days    = local.cfg.log_retention_days
}

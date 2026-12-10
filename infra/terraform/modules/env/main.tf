# Shared by every root stack: the environment comes from the workspace, the settings from
# the calling root's own config/common.yaml merged with config/<env>.yml (shallow merge,
# the env file wins). Each layer owns its config, so a change plans only that layer.
#   workspace staging -> config/staging.yml, production -> config/prod.yml
locals {
  env_files   = { staging = "staging.yml", production = "prod.yml" }
  environment = terraform.workspace
  env_file    = lookup(local.env_files, local.environment, "workspace-must-be-staging-or-production.yml")

  cfg = merge(
    yamldecode(file("${path.root}/config/common.yaml")),
    yamldecode(file("${path.root}/config/${local.env_file}")),
  )

  region    = var.region_override != "" ? var.region_override : var.default_region
  dr_region = coalesce(var.dr_region_override, try(local.cfg.dr_region, ""), local.region)
}

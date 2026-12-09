output "environment" {
  value = local.environment
}

output "cfg" {
  description = "Merged settings of <root>/config/common.yaml and <root>/config/<env>.yml."
  value       = local.cfg
}

output "region" {
  value = local.region
}

output "dr_region" {
  value = local.dr_region
}

output "name" {
  description = "Resource name prefix: conduit-<env>."
  value       = "conduit-${local.environment}"
}

output "default_tags" {
  value = {
    Project     = "conduit"
    Environment = local.environment
    ManagedBy   = "terraform"
    Stack       = var.stack
    Repository  = var.repository
  }
}

output "site_url" {
  value = module.platform.site_url

  precondition {
    condition     = local.environment != "production" || (local.cfg.domain_name != "" && local.cfg.route53_zone_id != "")
    error_message = "Production requires domain_name and route53_zone_id in config/prod.yml: the CloudFront -> ALB hop must be TLS."
  }
}

output "environment" {
  value = local.environment
}

output "cloudfront_distribution_id" {
  value = module.platform.cloudfront_distribution_id
}

output "spa_bucket" {
  value = module.platform.spa_bucket
}

output "ecs_cluster_name" {
  value = module.platform.ecs_cluster_name
}

output "ecs_service_name" {
  value = module.platform.ecs_service_name
}

output "service_inputs" {
  description = "Consumed by infra/terraform/service through terraform_remote_state."
  value       = module.platform.service_inputs
}

output "alb_dns_name" {
  value = module.platform.alb_dns_name
}

output "db_identifier" {
  value = module.platform.db_identifier
}

output "dumps_bucket" {
  value = module.platform.dumps_bucket
}

output "backup_vault" {
  value = module.platform.backup_vault
}

output "dashboard_url" {
  value = module.platform.dashboard_url
}

output "log_groups" {
  value = module.platform.log_groups
}

output "nat_public_ips" {
  value = module.platform.nat_public_ips
}

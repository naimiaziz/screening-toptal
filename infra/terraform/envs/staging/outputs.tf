output "site_url" {
  value = module.platform.site_url
}

output "cloudfront_distribution_id" {
  value = module.platform.cloudfront_distribution_id
}

output "spa_bucket" {
  value = module.platform.spa_bucket
}

output "app_asg_name" {
  value = module.platform.app_asg_name
}

output "ops_asg_name" {
  value = module.platform.ops_asg_name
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

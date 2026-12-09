output "site_url" {
  value = module.edge.site_url
}

output "cloudfront_distribution_id" {
  value = module.edge.distribution_id
}

output "spa_bucket" {
  value = module.edge.spa_bucket
}

output "app_asg_name" {
  value = module.compute.app_asg_name
}

output "ops_asg_name" {
  value = module.compute.ops_asg_name
}

output "alb_dns_name" {
  value = module.compute.alb_dns_name
}

output "db_identifier" {
  value = module.database.identifier
}

output "db_endpoint" {
  value = module.database.address
}

output "dumps_bucket" {
  value = module.backup.dumps_bucket
}

output "backup_vault" {
  value = module.backup.vault_name
}

output "dashboard_url" {
  value = module.monitoring.dashboard_url
}

output "alerts_topic_arn" {
  value = module.foundation.alerts_topic_arn
}

output "nat_public_ips" {
  value = module.network.nat_public_ips
}

output "log_groups" {
  value = {
    app        = module.foundation.log_group_app
    system     = module.foundation.log_group_system
    ops        = module.foundation.log_group_ops
    waf        = module.edge.waf_log_group
    cloudfront = module.edge.cloudfront_log_group
    rds        = "/aws/rds/instance/${module.database.identifier}/postgresql"
  }
}

output "edge" {
  value = module.edge
}

output "site_url" {
  value = module.edge.site_url

  precondition {
    condition     = local.environment != "production" || (local.domain.name != "" && local.domain.zone_id != "")
    error_message = "Production requires domain_name and route53_zone_id in foundation/config/prod.yml: the CloudFront -> ALB hop must be TLS."
  }
}

output "cloudfront_distribution_id" {
  value = module.edge.distribution_id
}

output "spa_bucket" {
  value = module.edge.spa_bucket
}

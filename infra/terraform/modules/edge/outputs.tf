output "distribution_id" {
  value = aws_cloudfront_distribution.this.id
}

output "distribution_domain" {
  value = aws_cloudfront_distribution.this.domain_name
}

output "site_url" {
  value = local.site_url
}

output "spa_bucket" {
  value = aws_s3_bucket.spa.id
}

output "waf_web_acl_name" {
  value = aws_wafv2_web_acl.this.name
}

output "waf_log_group" {
  value = aws_cloudwatch_log_group.waf.name
}

output "cloudfront_log_group" {
  value = aws_cloudwatch_log_group.cloudfront.name
}

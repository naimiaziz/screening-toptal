variable "name" {
  type = string
}

variable "environment" {
  type = string
}

variable "domain_name" {
  description = "Public FQDN of the site (e.g. conduit.example.com). Empty = use the *.cloudfront.net domain."
  type        = string
  default     = ""
}

variable "route53_zone_id" {
  type    = string
  default = ""
}

variable "api_origin_domain" {
  description = "Domain CloudFront uses to reach the ALB."
  type        = string
}

variable "api_origin_tls" {
  description = "Whether the ALB origin speaks HTTPS."
  type        = bool
}

variable "origin_verify_secret" {
  type      = string
  sensitive = true
}

variable "price_class" {
  type    = string
  default = "PriceClass_100"
}

variable "rate_limit_per_5min" {
  description = "Requests per IP per 5 minutes before WAF blocks."
  type        = number
  default     = 3000
}

variable "auth_rate_limit_per_5min" {
  description = "Requests per IP per 5 minutes to /api/users* (login/register) before WAF blocks."
  type        = number
  default     = 100
}

variable "log_retention_days" {
  type    = number
  default = 90
}

variable "force_destroy" {
  type    = bool
  default = false
}

# The Angular app loads Ionicons and Google Fonts from their CDNs and renders
# user-supplied avatar URLs, hence the img-src/style-src/font-src allowances.
variable "content_security_policy" {
  type    = string
  default = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com https://code.ionicframework.com; font-src 'self' https://fonts.gstatic.com https://code.ionicframework.com; img-src 'self' data: https:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'"
}

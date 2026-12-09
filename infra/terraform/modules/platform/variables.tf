variable "environment" {
  type = string
}

variable "region" {
  description = "Primary region (informational; the provider decides)."
  type        = string
}

# --- release -----------------------------------------------------------------
variable "ami_id" {
  description = "AMI of the release being deployed (built by Packer)."
  type        = string
}

variable "release_sha" {
  type = string
}

variable "artifacts_bucket" {
  description = "Shared release-artifact bucket created by infra/terraform/bootstrap."
  type        = string
}

# --- DNS / edge --------------------------------------------------------------
variable "domain_name" {
  description = "Public FQDN, e.g. conduit.example.com. Empty = *.cloudfront.net (no custom domain)."
  type        = string
  default     = ""
}

variable "route53_zone_id" {
  type    = string
  default = ""
}

variable "cloudfront_price_class" {
  type    = string
  default = "PriceClass_100"
}

# --- network -----------------------------------------------------------------
variable "vpc_cidr" {
  type = string
}

variable "az_count" {
  type    = number
  default = 2
}

variable "single_nat_gateway" {
  type    = bool
  default = false
}

variable "enable_interface_endpoints" {
  type    = bool
  default = false
}

# --- compute -----------------------------------------------------------------
variable "app_instance_type" {
  type = string
}

variable "app_min_size" {
  type = number
}

variable "app_max_size" {
  type = number
}

variable "app_desired_size" {
  type = number
}

# --- database ----------------------------------------------------------------
variable "db_instance_class" {
  type = string
}

variable "db_allocated_storage_gb" {
  type    = number
  default = 20
}

variable "db_max_allocated_storage_gb" {
  type    = number
  default = 200
}

variable "db_multi_az" {
  type = bool
}

variable "db_backup_retention_days" {
  type    = number
  default = 35
}

variable "db_performance_insights_retention_days" {
  type    = number
  default = 7
}

variable "db_connections_alarm" {
  type    = number
  default = 80
}

# --- backups -----------------------------------------------------------------
variable "backup_daily_retention_days" {
  type    = number
  default = 35
}

variable "backup_monthly_retention_days" {
  type    = number
  default = 365
}

variable "backup_vault_lock" {
  type    = bool
  default = false
}

# --- observability -----------------------------------------------------------
variable "log_retention_days" {
  type    = number
  default = 90
}

variable "access_log_retention_days" {
  type    = number
  default = 400
}

variable "alert_email" {
  type    = string
  default = ""
}

# --- safety ------------------------------------------------------------------
variable "ephemeral" {
  description = "Disposable environment: no deletion protection, immediate secret deletion, force-destroy buckets, no final snapshot."
  type        = bool
  default     = false
}

# --- edge protection -----------------------------------------------------------
variable "waf_rate_limit_per_5min" {
  description = "Per-IP request limit (5 min window) for the whole site."
  type        = number
  default     = 6000
}

variable "waf_auth_rate_limit_per_5min" {
  description = "Per-IP request limit (5 min window) for /api/users* (login, register)."
  type        = number
  default     = 100
}

variable "backup_dr_copy" {
  description = "Copy backups and replicate dumps to the dr region (see modules/backup)."
  type        = bool
  default     = true
}

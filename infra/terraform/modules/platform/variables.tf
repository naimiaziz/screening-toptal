variable "environment" {
  type = string
}

variable "region" {
  description = "Primary region (informational; the provider decides)."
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

# --- API service (ECS Fargate) ------------------------------------------------
variable "api_cpu" {
  description = "CPU units per API task (256 = 0.25 vCPU)."
  type        = number
}

variable "api_memory" {
  description = "Memory (MiB) per API task."
  type        = number
}

variable "api_min_tasks" {
  type = number
}

variable "api_max_tasks" {
  type = number
}

variable "use_fargate_spot" {
  type    = bool
  default = false
}

variable "cpu_architecture" {
  type    = string
  default = "X86_64"
}

variable "enable_exec" {
  type    = bool
  default = false
}

variable "container_insights" {
  type    = bool
  default = false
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

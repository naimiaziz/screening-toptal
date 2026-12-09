variable "name" {
  type = string
}

variable "environment" {
  type = string
}

variable "data_subnet_ids" {
  type = list(string)
}

variable "security_group_id" {
  type = string
}

variable "kms_key_arn" {
  type = string
}

variable "engine_version" {
  description = "PostgreSQL major (minor upgrades are automatic)."
  type        = string
  default     = "16"
}

variable "instance_class" {
  type = string
}

variable "allocated_storage_gb" {
  type    = number
  default = 20
}

variable "max_allocated_storage_gb" {
  description = "Storage autoscaling ceiling."
  type        = number
  default     = 100
}

variable "multi_az" {
  type    = bool
  default = true
}

variable "backup_retention_days" {
  description = "Automated backup / point-in-time-recovery window (max 35)."
  type        = number
  default     = 35
}

variable "deletion_protection" {
  type    = bool
  default = true
}

variable "skip_final_snapshot" {
  type    = bool
  default = false
}

variable "apply_immediately" {
  type    = bool
  default = false
}

variable "performance_insights_retention_days" {
  description = "7 (free tier) or a multiple of 31."
  type        = number
  default     = 7
}

variable "log_retention_days" {
  type    = number
  default = 90
}

variable "slow_query_log_ms" {
  description = "Statements slower than this are written to the PostgreSQL log (and shipped to CloudWatch)."
  type        = number
  default     = 500
}

variable "secret_recovery_days" {
  description = "Secrets Manager recovery window (0 = delete immediately; staging only)."
  type        = number
  default     = 7
}

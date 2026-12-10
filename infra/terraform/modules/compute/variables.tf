variable "name" {
  type = string
}

variable "environment" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "app_subnet_ids" {
  type = list(string)
}

variable "sg_alb_id" {
  type = string
}

variable "sg_app_id" {
  description = "Security group of the API tasks."
  type        = string
}

variable "sg_ops_id" {
  description = "Security group of the tools tasks (migrations, backups)."
  type        = string
}

variable "app_port" {
  type    = number
  default = 3000
}

# --- API service sizing (consumed by infra/terraform/service) ---------------------
variable "api_cpu" {
  description = "Fargate CPU units per API task (256 = 0.25 vCPU)."
  type        = number
}

variable "api_memory" {
  description = "Fargate memory (MiB) per API task."
  type        = number
}

variable "api_min_tasks" {
  type = number
}

variable "api_max_tasks" {
  type = number
}

variable "use_fargate_spot" {
  description = "Run the API on Fargate Spot (about 70% cheaper, can be interrupted with 2 minutes notice). Staging only."
  type        = bool
  default     = false
}

variable "cpu_architecture" {
  description = "X86_64 or ARM64 (Graviton, about 20% cheaper). Images must be built for the same platform."
  type        = string
  default     = "X86_64"
  validation {
    condition     = contains(["X86_64", "ARM64"], var.cpu_architecture)
    error_message = "cpu_architecture must be X86_64 or ARM64."
  }
}

variable "enable_exec" {
  description = "Allow ECS Exec (interactive shell into a running task, audited through SSM)."
  type        = bool
  default     = false
}

variable "container_insights" {
  description = "ECS Container Insights (per-task metrics; extra CloudWatch cost)."
  type        = bool
  default     = false
}

variable "target_cpu_percent" {
  type    = number
  default = 50
}

variable "target_requests_per_task" {
  description = "Target ALB requests per task per minute for target tracking."
  type        = number
  default     = 3000
}

variable "latency_p99_threshold_seconds" {
  type    = number
  default = 1.5
}

# --- wiring --------------------------------------------------------------------
variable "kms_key_arn" {
  type = string
}

variable "logs_bucket" {
  description = "S3 bucket for ALB access logs."
  type        = string
}

variable "log_group_app" {
  type = string
}

variable "log_group_ops" {
  type = string
}

variable "log_retention_days" {
  type    = number
  default = 90
}

variable "alerts_topic_arn" {
  type = string
}

variable "db_app_secret_arn" {
  type = string
}

variable "db_master_secret_arn" {
  type = string
}

variable "dumps_bucket" {
  description = "S3 bucket for logical database dumps (modules/backup)."
  type        = string
}

variable "origin_fqdn" {
  description = "FQDN CloudFront uses to reach the ALB over TLS. Empty = plain HTTP origin (demo without a domain)."
  type        = string
  default     = ""
}

variable "route53_zone_id" {
  type    = string
  default = ""
}

variable "origin_verify_secret" {
  description = "Shared secret CloudFront sends as X-Origin-Verify; the ALB refuses requests without it."
  type        = string
  sensitive   = true
}

variable "cors_origin" {
  type    = string
  default = ""
}

variable "deletion_protection" {
  type    = bool
  default = true
}

variable "secret_recovery_days" {
  type    = number
  default = 7
}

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
  type = string
}

variable "sg_ops_id" {
  type = string
}

variable "app_port" {
  type    = number
  default = 3000
}

variable "ami_id" {
  description = "AMI baked by Packer + Ansible for this release."
  type        = string
}

variable "release_sha" {
  description = "Git SHA of the deployed release (tag only; the AMI is the real artifact)."
  type        = string
  default     = "unknown"
}

variable "app_instance_type" {
  type = string
}

variable "ops_instance_type" {
  type    = string
  default = "t3.small"
}

variable "ops_enabled" {
  description = "Run the ops node (migrations, backups, restore verification)."
  type        = bool
  default     = true
}

variable "root_volume_gb" {
  type    = number
  default = 20
}

variable "ops_volume_gb" {
  type    = number
  default = 30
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

variable "target_cpu_percent" {
  type    = number
  default = 50
}

variable "target_requests_per_instance" {
  description = "Target ALB requests per instance per minute for target tracking."
  type        = number
  default     = 3000
}

variable "latency_p99_threshold_seconds" {
  type    = number
  default = 1.5
}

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

variable "log_group_system" {
  type = string
}

variable "log_group_ops" {
  type = string
}

variable "log_group_arns" {
  type = list(string)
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

variable "artifacts_bucket" {
  description = "Shared release-artifact bucket (bootstrap)."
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

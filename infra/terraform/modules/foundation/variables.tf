variable "name" {
  description = "Resource name prefix, e.g. conduit-staging."
  type        = string
}

variable "environment" {
  description = "Environment name (staging | production)."
  type        = string
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention for application/system/ops log groups."
  type        = number
  default     = 90
}

variable "access_log_retention_days" {
  description = "Retention of ALB access logs in S3."
  type        = number
  default     = 400
}

variable "alert_email" {
  description = "Email subscribed to the alerts topic (must confirm the subscription). Empty = no subscription."
  type        = string
  default     = ""
}

variable "force_destroy" {
  description = "Allow Terraform to delete non-empty buckets (staging only)."
  type        = bool
  default     = false
}

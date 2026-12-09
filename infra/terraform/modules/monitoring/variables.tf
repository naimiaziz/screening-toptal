variable "name" {
  type = string
}

variable "environment" {
  type = string
}

variable "region" {
  type = string
}

variable "alerts_topic_arn" {
  type = string
}

variable "log_group_app" {
  type = string
}

variable "log_group_ops" {
  type = string
}

variable "waf_log_group" {
  type = string
}

variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

variable "app_asg_name" {
  type = string
}

variable "app_min_size" {
  type = number
}

variable "db_identifier" {
  type = string
}

variable "cloudfront_distribution_id" {
  type = string
}

variable "waf_web_acl_name" {
  type = string
}

variable "rds_free_storage_alarm_gb" {
  type    = number
  default = 5
}

variable "rds_connections_alarm" {
  description = "Alarm threshold for DatabaseConnections (roughly 80% of max_connections for the instance class)."
  type        = number
  default     = 80
}

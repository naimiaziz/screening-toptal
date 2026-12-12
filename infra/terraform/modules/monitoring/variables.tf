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

variable "ecs_cluster_name" {
  type = string
}

variable "ecs_service_name" {
  type = string
}

variable "api_min_tasks" {
  description = "Minimum number of API tasks; fewer healthy targets than this raises an alarm."
  type        = number
}

variable "container_insights" {
  description = "Container Insights is on for the cluster (adds running/desired task counts to the dashboard)."
  type        = bool
  default     = false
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

variable "rds_memory_alarm_mib" {
  description = "Alarm when RDS FreeableMemory stays below this many MiB. Size it to the instance class: PostgreSQL keeps most of RAM as cache, so a small instance normally shows little free memory."
  type        = number
  default     = 128
}

variable "rds_connections_alarm" {
  description = "Alarm threshold for DatabaseConnections (roughly 80% of max_connections for the instance class)."
  type        = number
  default     = 80
}

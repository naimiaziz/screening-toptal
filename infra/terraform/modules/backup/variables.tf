variable "name" {
  type = string
}

variable "db_arn" {
  description = "ARN of the RDS instance to back up with AWS Backup."
  type        = string
}

variable "kms_key_arn" {
  description = "Primary-region CMK."
  type        = string
}

variable "alerts_topic_arn" {
  type = string
}

variable "daily_retention_days" {
  type    = number
  default = 35
}

variable "monthly_retention_days" {
  type    = number
  default = 365
}

variable "dump_retention_days" {
  description = "Retention of logical dumps in S3."
  type        = number
  default     = 90
}

variable "enable_vault_lock" {
  type    = bool
  default = false
}

variable "force_destroy" {
  type    = bool
  default = false
}

variable "enable_dr_copy" {
  description = "Copy AWS Backup recovery points and replicate the dump bucket to the second (dr) region. Turn off when the account cannot use a second region."
  type        = bool
  default     = true
}

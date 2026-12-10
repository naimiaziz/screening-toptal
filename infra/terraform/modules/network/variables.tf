variable "name" {
  type = string
}

variable "environment" {
  type = string
}

variable "cidr_block" {
  description = "VPC CIDR (a /16)."
  type        = string
}

variable "az_count" {
  description = "Number of Availability Zones (2 or 3)."
  type        = number
  default     = 2
  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3."
  }
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway (cheaper, staging) vs. one per AZ (production)."
  type        = bool
  default     = false
}

variable "enable_interface_endpoints" {
  description = "Create interface endpoints for SSM/CloudWatch/Secrets Manager so AWS API traffic never leaves the VPC."
  type        = bool
  default     = false
}

variable "app_port" {
  type    = number
  default = 3000
}

variable "alb_listener_port" {
  description = "Port the ALB listens on for CloudFront (443 with TLS, 80 without)."
  type        = number
  default     = 443
}

variable "kms_key_arn" {
  description = "CMK used to encrypt the flow-log group."
  type        = string
}

variable "flow_log_retention_days" {
  type    = number
  default = 90
}

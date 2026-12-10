# Everything else comes from ./config/*.yaml (see modules/env).
variable "region" {
  description = "Overrides region from config (the pipeline passes AWS_REGION). Empty: use config."
  type        = string
  default     = ""
}

variable "dr_region" {
  description = "Overrides dr_region from config (AWS_DR_REGION). Empty: use config."
  type        = string
  default     = ""
}

variable "stack" {
  description = "Name of the calling stack (used for the Stack tag)."
  type        = string
}

variable "default_region" {
  description = "Region of every environment unless overridden."
  type        = string
  default     = "eu-north-1"
}

variable "repository" {
  description = "GitHub repository, used only for the Repository tag."
  type        = string
  default     = "naimiaziz/screening-toptal"
}

variable "region_override" {
  description = "Overrides the region (the pipeline passes AWS_REGION). Empty: default_region."
  type        = string
  default     = ""
}

variable "dr_region_override" {
  description = "Overrides dr_region from config (AWS_DR_REGION). Empty: config, else the region."
  type        = string
  default     = ""
}

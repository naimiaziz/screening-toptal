variable "region" {
  description = "Primary AWS region."
  type        = string
  default     = "eu-west-1"
}

variable "dr_region" {
  description = "Second region used for backup copies (must match envs/*/terraform.tfvars)."
  type        = string
  default     = "eu-central-1"
}

variable "github_repo" {
  description = "GitHub repository allowed to assume the pipeline roles, as owner/name."
  type        = string
}

variable "default_branch" {
  description = "Branch whose workflows may assume the build role."
  type        = string
  default     = "main"
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider. Set false if the account already has one (only one per URL is allowed)."
  type        = bool
  default     = true
}

variable "release_retention_days" {
  description = "How long release tarballs are kept in the artifact bucket."
  type        = number
  default     = 180
}

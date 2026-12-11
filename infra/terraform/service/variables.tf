variable "region" {
  description = "Overrides region from config (the pipeline passes AWS_REGION). Empty: use config."
  type        = string
  default     = ""
}

variable "state_bucket" {
  description = "Terraform state bucket the cluster layer is read from. Empty: conduit-tfstate-<account-id>."
  type        = string
  default     = ""
}

# --- release inputs, supplied by ops/scripts/deploy/deploy.sh on every deploy --------
variable "release_sha" {
  description = "Git sha of the release (shown in the API's x-app-version header)."
  type        = string
}

variable "schema_version" {
  description = "Fingerprint of the migrations + roles.sql last applied to this environment's database (set by deploy.sh; lets it skip the migration task when nothing changed)."
  type        = string
  default     = ""
}

variable "api_image" {
  description = "API image pinned by digest: <account>.dkr.ecr.<region>.amazonaws.com/conduit/api@sha256:..."
  type        = string
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.api_image))
    error_message = "api_image must be pinned by digest (repo@sha256:...), never by a mutable tag."
  }
}

variable "tools_image" {
  description = "Tools image (migrations, backups) pinned by digest."
  type        = string
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.tools_image))
    error_message = "tools_image must be pinned by digest (repo@sha256:...), never by a mutable tag."
  }
}

variable "api_enabled" {
  description = "Create/keep the API service. False only on the very first deployment, before migrations have created the schema."
  type        = bool
  default     = true
}


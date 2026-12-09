variable "environment" {
  type    = string
  default = "staging"
}

variable "region" {
  description = "Primary AWS region. The pipeline and ops/scripts/deploy/deploy.sh pass it from AWS_REGION, overriding terraform.tfvars."
  type        = string
}

variable "dr_region" {
  description = "Second region for backup copies. Only used when enable_dr_copy is true; empty means the primary region."
  type        = string
  default     = ""
}

variable "enable_dr_copy" {
  description = "Copy backups and dumps to dr_region. False on accounts locked to one region."
  type        = bool
  default     = true
}

variable "repository" {
  description = "owner/repo, used only for tagging."
  type        = string
  default     = "toptal/conduit-delivery"
}

# --- supplied by the pipeline on every deploy --------------------------------
variable "ami_id" {
  description = "AMI of the release to run."
  type        = string
}

variable "release_sha" {
  type = string
}

variable "artifacts_bucket" {
  type = string
}

# --- configuration (terraform.tfvars) ----------------------------------------
variable "domain_name" {
  type    = string
  default = ""
}

variable "route53_zone_id" {
  type    = string
  default = ""
}

variable "alert_email" {
  type    = string
  default = ""
}

variable "first_deploy" {
  description = "Bootstrap run: create the platform with ZERO app nodes so the ops node can create the schema and DB role first (ops/scripts/deploy/deploy.sh sets this automatically)."
  type        = bool
  default     = false
}

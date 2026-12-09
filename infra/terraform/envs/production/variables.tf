variable "environment" {
  type    = string
  default = "production"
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
  description = "Public hostname of the site, e.g. conduit.example.com. Required in production: it enables TLS between CloudFront and the ALB (origin.<domain>), without which the X-Origin-Verify secret would travel in clear text."
  type        = string
  default     = ""

  validation {
    condition     = length(var.domain_name) > 0
    error_message = "Production requires domain_name (and route53_zone_id): the CloudFront -> ALB hop must be TLS. Only staging may run without a domain."
  }
}

variable "route53_zone_id" {
  description = "Route 53 hosted zone that contains domain_name."
  type        = string
  default     = ""

  validation {
    condition     = length(var.route53_zone_id) > 0
    error_message = "Production requires route53_zone_id (certificate validation and DNS records are created there)."
  }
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

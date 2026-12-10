variable "region" {
  description = "Primary AWS region. Must equal the AWS_REGION GitHub variable: the state bucket and pipeline roles are scoped to it."
  type        = string
  default     = "eu-north-1"
}

variable "dr_region" {
  description = "Second region the deploy roles may use for backup copies (must match dr_region in database/config/*.yaml). Empty: primary region only."
  type        = string
  default     = ""
}

variable "github_repo" {
  description = "GitHub repository allowed to assume the pipeline roles, as owner/name."
  type        = string
}

variable "github_owner_id" {
  description = "Numeric GitHub id of the repository owner. GitHub's OIDC subject now embeds it (repo:owner@<id>/name@<id>:...), which also stops a re-registered owner/repo name from matching. Find it with: curl -s https://api.github.com/users/<owner> | jq .id"
  type        = string
  default     = ""
}

variable "github_repo_id" {
  description = "Numeric GitHub id of the repository (curl -s https://api.github.com/repos/<owner>/<name> | jq .id)."
  type        = string
  default     = ""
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

variable "ecr_repositories" {
  description = "Container repositories (conduit/<name>): the API service image and the tools image for migrations and backups."
  type        = list(string)
  default     = ["api", "tools"]
}

variable "ecr_keep_images" {
  description = "Images kept per repository (older releases expire; this is the rollback window)."
  type        = number
  default     = 50
}

variable "bucket" {
  description = "Terraform state bucket (conduit-tfstate-<account-id>)."
  type        = string
}

variable "region" {
  type = string
}

variable "environment" {
  type = string
}

variable "layers" {
  description = "Lower layers to read, e.g. [\"foundation\", \"network\"]."
  type        = list(string)
}

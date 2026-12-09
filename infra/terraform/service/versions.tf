terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration; one workspace per environment (state envs/<env>/service.tfstate):
  #   tofu init -backend-config=backend.hcl -backend-config="bucket=conduit-tfstate-<account-id>"
  #   tofu workspace select -or-create staging
  backend "s3" {}
}

provider "aws" {
  region = local.region
  default_tags {
    tags = {
      Project     = "conduit"
      Environment = local.environment
      ManagedBy   = "terraform"
      Stack       = "service"
      Repository  = local.cfg.repository
    }
  }
}

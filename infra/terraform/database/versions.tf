terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Partial configuration; state envs/<workspace>/database.tfstate (see backend.hcl):
  #   tofu init -backend-config=backend.hcl -backend-config="bucket=conduit-tfstate-<account-id>"
  #   tofu workspace select -or-create staging
  backend "s3" {}
}

provider "aws" {
  region = module.env.region
  default_tags {
    tags = module.env.default_tags
  }
}

provider "aws" {
  alias  = "dr"
  region = module.env.dr_region
  default_tags {
    tags = module.env.default_tags
  }
}

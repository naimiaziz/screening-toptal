terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration; state envs/<workspace>/entrypoint.tfstate (see backend.hcl):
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
  alias  = "us_east_1"
  region = "us-east-1" # CloudFront certificates and WAF live in us-east-1
  default_tags {
    tags = module.env.default_tags
  }
}

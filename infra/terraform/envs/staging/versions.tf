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

  # Partial configuration: the bucket name is supplied at init time
  #   tofu init -backend-config=backend.hcl -backend-config="bucket=conduit-tfstate-<account-id>"
  backend "s3" {}
}

locals {
  default_tags = {
    Project     = "conduit"
    Environment = var.environment
    ManagedBy   = "terraform"
    Repository  = var.repository
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = local.default_tags
  }
}

# CloudFront certificates, WAF (scope CLOUDFRONT) and CloudFront logs must live in us-east-1.
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
  default_tags {
    tags = local.default_tags
  }
}

# Second region for backup copies and dump replicas. Falls back to the primary region
# when dr_region is empty, so a single-region account needs no extra setting.
provider "aws" {
  alias  = "dr"
  region = var.dr_region != "" ? var.dr_region : var.region
  default_tags {
    tags = local.default_tags
  }
}

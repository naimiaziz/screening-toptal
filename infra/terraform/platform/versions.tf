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

  backend "s3" {}
}

locals {
  default_tags = {
    Project     = "conduit"
    Environment = local.environment
    ManagedBy   = "terraform"
    Repository  = local.cfg.repository
  }
}

provider "aws" {
  region = local.region
  default_tags {
    tags = local.default_tags
  }
}

provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
  default_tags {
    tags = local.default_tags
  }
}

provider "aws" {
  alias  = "dr"
  region = local.dr_region
  default_tags {
    tags = local.default_tags
  }
}

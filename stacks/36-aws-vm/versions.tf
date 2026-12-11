terraform {
  required_version = ">= 1.10.0"

  backend "s3" {} # partial config: see backend/common.hcl and the Makefile

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
  }
}

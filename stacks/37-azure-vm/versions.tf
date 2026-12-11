terraform {
  required_version = ">= 1.10.0"

  backend "s3" {} # partial config: see backend/common.hcl and the Makefile

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
  }
}

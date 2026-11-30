# All settings come from config/ (ADR-0006). Do not hard-code values here.
locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))

  tags = merge(local.account.tags, {
    stack = "00-bootstrap"
  })
}

provider "aws" {
  region = local.account.region
  default_tags {
    tags = local.tags
  }
}

resource "terraform_data" "config_guard" {
  lifecycle {
    precondition {
      condition     = local.account.tags.owner != "" && local.account.tags["cost-center"] != ""
      error_message = "config/account.yaml: tags.owner and tags.cost-center are REQUIRED."
    }
  }
}

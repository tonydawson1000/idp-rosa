# All settings come from config/ (ADR-0006). Do not hard-code values here.
variable "env" {
  description = "Environment name; selects config/<env>/. Set by the Makefile (TF_VAR_env)."
  type        = string
}

locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))
  network    = yamldecode(file("${local.config_dir}/${var.env}/network.yaml"))

  tags = merge(local.account.tags, try(local.network.tags, {}), {
    environment = var.env
    stack       = "20-network"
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
      condition = (
        length(local.network.private_subnet_cidrs) == length(local.network.availability_zones) &&
        length(local.network.public_subnet_cidrs) == length(local.network.availability_zones)
      )
      error_message = "config/${var.env}/network.yaml: need exactly one private and one public subnet CIDR per availability zone."
    }
    precondition {
      condition     = alltrue([for az in local.network.availability_zones : startswith(az, local.account.region)])
      error_message = "config/${var.env}/network.yaml: availability_zones must be in region ${local.account.region}."
    }
  }
}

# All settings come from config/ (ADR-0006). Do not hard-code values here.
variable "env" {
  description = "Environment name; selects config/<env>/. Set by the Makefile (TF_VAR_env)."
  type        = string
}

variable "state_bucket" {
  description = "Remote state bucket, used to read lower layers. Set by the Makefile (TF_VAR_state_bucket)."
  type        = string
}

locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))
  cluster    = yamldecode(file("${local.config_dir}/${var.env}/cluster.yaml"))
  vm         = yamldecode(file("${local.config_dir}/${var.env}/aws-vm.yaml"))

  tags = merge(local.account.tags, {
    env     = var.env
    cluster = local.cluster.cluster_name
    stack   = "36-aws-vm"
    ttl     = "persistent"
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
      condition     = local.vm.disk_gb.min <= local.vm.disk_gb.max
      error_message = "config/${var.env}/aws-vm.yaml: disk_gb.min must not be greater than disk_gb.max."
    }
    # Secrets live under this environment's prefix only, so one environment's VMs never reach another's secrets.
    precondition {
      condition     = local.vm.secret_prefix == "idp/${var.env}/vm"
      error_message = "config/${var.env}/aws-vm.yaml: secret_prefix must be idp/${var.env}/vm."
    }
  }
}

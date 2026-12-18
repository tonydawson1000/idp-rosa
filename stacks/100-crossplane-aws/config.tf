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

  # Optional: an environment without config/<env>/crossplane.yaml gets no S3 provider role.
  crossplane_file = "${local.config_dir}/${var.env}/crossplane.yaml"
  crossplane      = fileexists(local.crossplane_file) ? yamldecode(file(local.crossplane_file)) : null

  tags = merge(local.account.tags, {
    env     = var.env
    cluster = local.cluster.cluster_name
    stack   = "100-crossplane-aws"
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
    # The S3 provider role may only ever reach buckets under its own prefix: never the Terraform state bucket.
    precondition {
      condition = local.crossplane == null ? true : (
        can(regex("^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$", local.crossplane.bucket_prefix)) &&
        !startswith(local.account.state.bucket_prefix, local.crossplane.bucket_prefix) &&
        !startswith(local.crossplane.bucket_prefix, local.account.state.bucket_prefix)
      )
      error_message = "config/${var.env}/crossplane.yaml: bucket_prefix must match ^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$ and must not overlap state.bucket_prefix in config/account.yaml."
    }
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

# All settings come from config/ (ADR-0006). Do not hard-code values here.
variable "env" {
  description = "Environment name; selects config/<env>/. Set by the Makefile (TF_VAR_env)."
  type        = string
}

locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))
  cluster    = yamldecode(file("${local.config_dir}/${var.env}/cluster.yaml"))

  # Optional: an environment without config/<env>/crossplane.yaml gets no Crossplane role.
  crossplane_file = "${local.config_dir}/${var.env}/crossplane.yaml"
  crossplane      = fileexists(local.crossplane_file) ? yamldecode(file(local.crossplane_file)) : null

  tags = merge(local.account.tags, {
    env     = var.env
    cluster = local.cluster.cluster_name
    stack   = "30-cluster-iam"
    ttl     = "persistent"
  })
}

provider "aws" {
  region = local.account.region
  default_tags {
    tags = local.tags
  }
}

# Authenticates with RHCS_CLIENT_ID / RHCS_CLIENT_SECRET (Red Hat service account) from the environment.
provider "rhcs" {}

resource "terraform_data" "config_guard" {
  lifecycle {
    # The Crossplane role may only ever reach buckets under its own prefix: never the Terraform state bucket.
    precondition {
      condition = local.crossplane == null ? true : (
        can(regex("^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$", local.crossplane.bucket_prefix)) &&
        !startswith(local.account.state.bucket_prefix, local.crossplane.bucket_prefix) &&
        !startswith(local.crossplane.bucket_prefix, local.account.state.bucket_prefix)
      )
      error_message = "config/${var.env}/crossplane.yaml: bucket_prefix must match ^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$ and must not overlap state.bucket_prefix in config/account.yaml."
    }
  }
}

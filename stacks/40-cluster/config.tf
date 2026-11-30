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

  tags = merge(local.account.tags, try(local.cluster.tags, {}), {
    environment = var.env
    cluster     = local.cluster.cluster_name
    stack       = "40-cluster"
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
    precondition {
      condition     = local.cluster.openshift_version != null
      error_message = "config/${var.env}/cluster.yaml: openshift_version is REQUIRED (see `rosa list versions --hosted-cp`)."
    }
    precondition {
      condition     = local.cluster.compute.machine_type != null
      error_message = "config/${var.env}/cluster.yaml: compute.machine_type is REQUIRED (see `rosa list instance-types --hosted-cp`)."
    }
  }
}

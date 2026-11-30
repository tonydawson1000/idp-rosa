# All settings come from config/ (ADR-0006). Do not hard-code values here.
variable "env" {
  description = "Environment name; selects config/<env>/. Set by the Makefile (TF_VAR_env)."
  type        = string
}

locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))
  cluster    = yamldecode(file("${local.config_dir}/${var.env}/cluster.yaml"))

  tags = merge(local.account.tags, {
    environment = var.env
    cluster     = local.cluster.cluster_name
    stack       = "30-cluster-iam"
    ttl         = "persistent"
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

# Lower layers (ADR-0004). Keys must match the Makefile's state key layout.
data "terraform_remote_state" "account_roles" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${local.account.project}/account/010-account-roles/terraform.tfstate"
    region = local.account.region
  }
}

data "terraform_remote_state" "network" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${local.account.project}/${var.env}/020-network/terraform.tfstate"
    region = local.account.region
  }
}

data "terraform_remote_state" "cluster_iam" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${local.account.project}/${var.env}/030-cluster-iam/terraform.tfstate"
    region = local.account.region
  }
}

# All settings come from config/ (ADR-0006). Do not hard-code values here.
# Account-scoped stack: not per environment.
locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))

  tags = merge(local.account.tags, {
    stack = "10-account-roles"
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
      condition     = local.account.tags.owner != "" && local.account.tags["cost-center"] != ""
      error_message = "config/account.yaml: tags.owner and tags.cost-center are REQUIRED."
    }
    precondition {
      condition     = local.account.budget.monthly_limit_usd != null && length(local.account.budget.alert_emails) > 0
      error_message = "config/account.yaml: budget.monthly_limit_usd and budget.alert_emails are REQUIRED."
    }
    precondition {
      condition     = !startswith(lower(local.account.account_roles.prefix), "managedopenshift")
      error_message = "config/account.yaml: account_roles.prefix must not collide with the pre-existing ManagedOpenShift roles (ADR-0007)."
    }
  }
}

# All settings come from config/ (ADR-0006). Do not hard-code values here.
# Account-scoped stack: not per environment.
variable "budget_alert_emails" {
  description = "Budget alert recipients. Kept out of git (no personal data in the repo): set TF_VAR_budget_alert_emails, e.g. '[\"team@example.com\"]'."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.budget_alert_emails) > 0 && length(var.budget_alert_emails) <= 10
    error_message = "Set TF_VAR_budget_alert_emails to a JSON list of 1-10 email addresses (AWS Budgets limit per notification)."
  }
  validation {
    condition     = alltrue([for e in var.budget_alert_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))])
    error_message = "TF_VAR_budget_alert_emails contains an invalid email address."
  }
}

locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))

  # Account-scoped: env is "account" (matching the state key idp-rosa/account/...), and nothing here is cycled.
  tags = merge(local.account.tags, {
    env   = "account"
    stack = "010-account-roles"
    ttl   = "persistent"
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
      condition     = local.account.budget.monthly_limit_usd != null
      error_message = "config/account.yaml: budget.monthly_limit_usd is REQUIRED."
    }
    precondition {
      condition     = !startswith(lower(local.account.account_roles.prefix), "managedopenshift")
      error_message = "config/account.yaml: account_roles.prefix must not start with ManagedOpenShift, the rosa CLI's default prefix, which the account's OCM role uses (ADR-0031)."
    }
  }
}

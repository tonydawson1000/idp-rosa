# ROSA HCP account-wide IAM roles (Installer, Support, Worker) under our own prefix.
# Coexists with the pre-existing ManagedOpenShift-* roles; see ADR-0007.
module "account_roles" {
  source  = "terraform-redhat/rosa-hcp/rhcs//modules/account-iam-resources"
  version = "1.7.7"

  account_role_prefix = local.account.account_roles.prefix
  tags                = local.tags

  depends_on = [terraform_data.config_guard]
}

# Account-wide monthly cost budget. Account-wide (not tag-filtered) on purpose: ROSA service fees
# billed via AWS Marketplace do not carry resource tags. See docs/runbooks/cost-check.md.
resource "aws_budgets_budget" "monthly" {
  name         = "${local.account.project}-account-monthly"
  budget_type  = "COST"
  limit_amount = tostring(local.account.budget.monthly_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = toset(local.account.budget.alert_thresholds_percent)
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = local.account.budget.alert_emails
    }
  }

  depends_on = [terraform_data.config_guard]
}

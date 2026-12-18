# ROSA HCP account-wide IAM roles (Installer, Support, Worker) under our own prefix.
# Never ManagedOpenShift-*: the rosa CLI's default prefix, which the account's OCM role uses (ADR-0031).
module "account_roles" {
  source  = "terraform-redhat/rosa-hcp/rhcs//modules/account-iam-resources"
  version = "1.7.7"

  account_role_prefix = local.account.account_roles.prefix
  tags                = local.tags

  depends_on = [terraform_data.config_guard]
}

# Account-wide monthly cost budget (ADR-0017). Account-wide (not tag-filtered) on purpose: ROSA service fees
# billed via AWS Marketplace do not carry resource tags. See docs/runbooks/cost-check.md.
resource "aws_budgets_budget" "monthly" {
  name         = "${local.account.project}-account-monthly"
  budget_type  = "COST"
  limit_amount = tostring(local.account.budget.monthly_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Gross usage by default: credits (and refunds) would otherwise hide real spend (ADR-0017).
  cost_types {
    include_credit = local.account.budget.include_credits
    include_refund = local.account.budget.include_credits
  }

  dynamic "notification" {
    for_each = toset(local.account.budget.alert_thresholds_percent)
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = var.budget_alert_emails
    }
  }

  dynamic "notification" {
    for_each = local.account.budget.forecast_alert_percent == null ? [] : [local.account.budget.forecast_alert_percent]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "FORECASTED"
      subscriber_email_addresses = var.budget_alert_emails
    }
  }

  depends_on = [terraform_data.config_guard]
}

# Account-wide S3 Block Public Access (ADR-0022, ADR-0024): a backstop under every bucket's own settings, including
# Crossplane's. Checked before turning on (2026-12-08): no bucket in the account was public, and the account had no
# setting of its own. The setting is the account's, not this stack's: switching it off in config, or destroying this
# stack, REMOVES account-wide Block Public Access.
resource "aws_s3_account_public_access_block" "this" {
  count = local.account.guardrails.s3_block_public_access ? 1 : 0

  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true

  depends_on = [terraform_data.config_guard]
}

# IAM Access Analyzer, external-access type (free), in the account region (ADR-0024): reports any bucket, role or key
# shared with another account, which Block Public Access doesn't cover. The paid unused-access type is not used.
resource "aws_accessanalyzer_analyzer" "external_access" {
  count = local.account.guardrails.access_analyzer ? 1 : 0

  analyzer_name = "${local.account.project}-external-access"
  type          = "ACCOUNT"

  depends_on = [terraform_data.config_guard]
}

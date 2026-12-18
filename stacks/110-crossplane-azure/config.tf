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
  azure      = yamldecode(file("${local.config_dir}/${var.env}/azure.yaml"))
  vm         = yamldecode(file("${local.config_dir}/${var.env}/azure-vm.yaml"))

  # Stack 030's output has no scheme; tokens carry "iss: https://...", and Azure matches the issuer exactly.
  issuer_raw = data.terraform_remote_state.cluster_iam.outputs.oidc_endpoint_url
  issuer     = startswith(local.issuer_raw, "https://") ? local.issuer_raw : "https://${local.issuer_raw}"

  # azurerm has no default tags: every resource here sets tags = local.tags.
  tags = merge(local.account.tags, {
    env     = var.env
    cluster = local.cluster.cluster_name
    stack   = "110-crossplane-azure"
    ttl     = "persistent"
  })
}

# Signs in with the Azure CLI (az login). The subscription comes from ARM_SUBSCRIPTION_ID in the private environment
# file, never from git; the config guard checks it is the configured one.
provider "azurerm" {
  features {}
  # Nothing here needs resource providers registered beyond the defaults; don't register on the subscription's behalf.
  resource_provider_registrations = "none"
}

data "azurerm_subscription" "current" {}

resource "terraform_data" "config_guard" {
  lifecycle {
    precondition {
      condition     = data.azurerm_subscription.current.display_name == local.azure.subscription_name
      error_message = "The Azure subscription selected by ARM_SUBSCRIPTION_ID is not '${local.azure.subscription_name}' (config/${var.env}/azure.yaml). Check ARM_SUBSCRIPTION_ID in your environment file."
    }
    precondition {
      condition = (
        can(regex("^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$", local.azure.group_prefix)) &&
        !startswith(local.azure.identity.resource_group, local.azure.group_prefix)
      )
      error_message = "config/${var.env}/azure.yaml: group_prefix must match ^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$, and identity.resource_group must not start with it (Crossplane must never manage its own identity's group)."
    }
    precondition {
      condition     = local.vm.disk_gb.min <= local.vm.disk_gb.max
      error_message = "config/${var.env}/azure-vm.yaml: disk_gb.min must not be greater than disk_gb.max."
    }
    precondition {
      condition     = !startswith(local.vm.resource_group, local.azure.group_prefix) && local.vm.resource_group != local.azure.identity.resource_group
      error_message = "config/${var.env}/azure-vm.yaml: resource_group must not start with azure.yaml's group_prefix (the resource group golden path's) and must not be the identity resource group."
    }
    precondition {
      condition     = local.vm.provider_config != "default" && local.vm.identity.name != local.azure.identity.name
      error_message = "config/${var.env}/azure-vm.yaml: the VM providers need their own identity and provider configuration, not the resource group identity's ('default')."
    }
  }
}

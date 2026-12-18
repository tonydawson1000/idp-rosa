# Crossplane's Azure identities (ADR-0025, ADR-0027, ADR-0030): one resource group that holds both managed identities,
# guarded by one delete lock. This file: the group, the lock, and the resource group golden path's identity. vm.tf:
# the virtual machine golden path's identity and its own resource group.

locals {
  subject = "system:serviceaccount:${local.azure.provider.namespace}:${local.azure.provider.service_account}"

  # What makes a Crossplane group non-compliant: wrong region, or a required tag missing or empty.
  group_violations = concat(
    [{ field = "location", notEquals = local.azure.location }],
    [for t in local.azure.required_tags : { anyOf = [{ field = "tags['${t}']", exists = "false" }, { field = "tags['${t}']", equals = "" }] }],
  )
}

# The managed identity Crossplane's Azure provider signs in as. An Azure resource, not an app registration: needs
# rights on the subscription only, none in the directory (ADR-0025).
resource "azurerm_resource_group" "identity" {
  name     = local.azure.identity.resource_group
  location = local.azure.location
  tags     = local.tags
}

# The resource group identity may delete resource groups, including this one (Azure can't exclude it by name). A lock
# it can't remove (no Microsoft.Authorization rights) keeps it from deleting itself, or the VM identity beside it.
#
# Azure applies a lock to everything in its scope, so nothing in this group can be deleted while the lock exists. The
# lock therefore depends on everything in the group: Terraform creates it last and, on a confirmed destroy, removes it
# first (ADR-0030). Anything new in this group must be added to depends_on, or a destroy fails on the lock.
resource "azurerm_management_lock" "identity" {
  name       = "idp-protect-crossplane-identity"
  scope      = azurerm_resource_group.identity.id
  lock_level = "CanNotDelete"
  notes      = "Crossplane's identities (stack 110-crossplane-azure, ADR-0025, ADR-0030)."

  depends_on = [
    azurerm_user_assigned_identity.crossplane,
    azurerm_federated_identity_credential.crossplane,
    azurerm_user_assigned_identity.vm,
    azurerm_federated_identity_credential.compute,
    azurerm_federated_identity_credential.network,
    azurerm_federated_identity_credential.keyvault,
    azurerm_federated_identity_credential.devtestlab,
  ]
}

resource "azurerm_user_assigned_identity" "crossplane" {
  name                = local.azure.identity.name
  resource_group_name = azurerm_resource_group.identity.name
  location            = azurerm_resource_group.identity.location
  tags                = local.tags
}

# Trust exactly one service account of our cluster, for Azure's token-exchange audience. The issuer is stack 030's
# managed OIDC config, which survives the daily rebuild. No client secret exists anywhere.
resource "azurerm_federated_identity_credential" "crossplane" {
  name                      = "${local.cluster.cluster_name}-${local.azure.provider.service_account}"
  user_assigned_identity_id = azurerm_user_assigned_identity.crossplane.id
  issuer                    = local.issuer
  subject                   = local.subject
  audience                  = ["api://AzureADTokenExchange"]
}

# Resource groups only: read, create, change tags, delete. Nothing inside a group. Azure can't limit this by name;
# the policy below and the cluster's admission policy narrow it (residual risk in ADR-0025).
resource "azurerm_role_definition" "crossplane_groups" {
  name        = "${local.azure.identity.name}-resource-groups"
  scope       = data.azurerm_subscription.current.id
  description = "Crossplane (idp-rosa ${var.env}): manage resource groups only. Stack 110-crossplane-azure, ADR-0025."

  permissions {
    actions = [
      "Microsoft.Resources/subscriptions/read",
      "Microsoft.Resources/subscriptions/resourceGroups/read",
      "Microsoft.Resources/subscriptions/resourceGroups/write",
      "Microsoft.Resources/subscriptions/resourceGroups/delete",
      # Read-only: lets the provider refuse to delete a group that still holds resources.
      "Microsoft.Resources/subscriptions/resourceGroups/resources/read",
      # Read-only: polling a group deletion's progress.
      "Microsoft.Resources/subscriptions/operationresults/read",
      # No Microsoft.Resources/tags/*: tags are set through the group itself (resourceGroups/write, which the policy
      # below checks); the tags API would reach every resource in the subscription.
    ]
    not_actions = []
  }

  assignable_scopes = [data.azurerm_subscription.current.id]
}

resource "azurerm_role_assignment" "crossplane_groups" {
  scope              = data.azurerm_subscription.current.id
  role_definition_id = azurerm_role_definition.crossplane_groups.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.crossplane.principal_id
  principal_type     = "ServicePrincipal"
  description        = "Crossplane Azure provider (idp-rosa ${var.env}), ADR-0025"
}

# Guardrail: a Crossplane resource group must be in the allowed region, named under the prefix, tagged
# idp:managed-by=crossplane, and carry every required tag with a value. Only groups tagged as Crossplane's or named
# under the prefix are in scope, so nothing else in the subscription is affected. Deny applies to create and update,
# never to delete.
resource "azurerm_policy_definition" "crossplane_groups" {
  name         = "${local.azure.identity.name}-groups"
  policy_type  = "Custom"
  mode         = "All"
  display_name = "idp-rosa ${var.env}: Crossplane resource groups stay in ${local.azure.location}, under ${local.azure.group_prefix}-*, fully tagged"
  description  = "Stack 110-crossplane-azure, ADR-0025."

  # Two ways into scope, so a group can't escape by dropping its tag: tagged as Crossplane's, or named under the prefix.
  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.Resources/subscriptions/resourceGroups" },
        {
          anyOf = [
            {
              allOf = [
                { field = "tags['idp:managed-by']", equals = "crossplane" },
                { anyOf = concat([{ field = "name", notLike = "${local.azure.group_prefix}-*" }], local.group_violations) },
              ]
            },
            {
              allOf = [
                { field = "name", like = "${local.azure.group_prefix}-*" },
                { anyOf = concat([{ field = "tags['idp:managed-by']", notEquals = "crossplane" }], local.group_violations) },
              ]
            },
          ]
        },
      ]
    }
    then = { effect = "deny" }
  })
}

resource "azurerm_subscription_policy_assignment" "crossplane_groups" {
  name                 = "${local.azure.identity.name}-groups"
  subscription_id      = data.azurerm_subscription.current.id
  policy_definition_id = azurerm_policy_definition.crossplane_groups.id
  display_name         = azurerm_policy_definition.crossplane_groups.display_name
  description          = "Stack 110-crossplane-azure, ADR-0025."
}

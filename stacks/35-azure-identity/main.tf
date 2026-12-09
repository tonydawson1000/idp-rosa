locals {
  # Stack 30's output has no scheme; tokens carry "iss: https://...", and Azure matches the issuer exactly.
  issuer_raw = data.terraform_remote_state.cluster_iam.outputs.oidc_endpoint_url
  issuer     = startswith(local.issuer_raw, "https://") ? local.issuer_raw : "https://${local.issuer_raw}"
  subject    = "system:serviceaccount:${local.azure.provider.namespace}:${local.azure.provider.service_account}"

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

# The identity may delete resource groups, including this one (Azure can't exclude it by name). A lock it can't remove
# (no Microsoft.Authorization rights) keeps it from deleting itself. A confirmed destroy of this stack removes the lock
# first.
resource "azurerm_management_lock" "identity" {
  name       = "idp-protect-crossplane-identity"
  scope      = azurerm_resource_group.identity.id
  lock_level = "CanNotDelete"
  notes      = "Crossplane's own identity (stack 35-azure-identity, ADR-0025)."
}

resource "azurerm_user_assigned_identity" "crossplane" {
  name                = local.azure.identity.name
  resource_group_name = azurerm_resource_group.identity.name
  location            = azurerm_resource_group.identity.location
  tags                = local.tags
}

# Trust exactly one service account of our cluster, for Azure's token-exchange audience. The issuer is stack 30's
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
  description = "Crossplane (idp-rosa ${var.env}): manage resource groups only. Stack 35-azure-identity, ADR-0025."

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
  description  = "Stack 35-azure-identity, ADR-0025."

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
  description          = "Stack 35-azure-identity, ADR-0025."
}

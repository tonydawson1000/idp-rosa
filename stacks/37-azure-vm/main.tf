# The Azure virtual machine golden path's identity and its resource group (ADR-0027). Kept across cluster rebuilds,
# like the OIDC configuration it trusts (stack 30). No client secret exists.
#
# - One resource group that holds every golden-path VM's resources. The VM identity's role is assigned on this group
#   only: it can't see or change anything else in the subscription (which holds resources that aren't the platform's).
# - One managed identity for the four VM providers (compute, network, key vault, dev test lab), with one federated
#   credential per provider service account.
# - A custom role on the group: VMs, OS disks, networks, network security groups, interfaces, key vaults and their
#   access policies, shutdown schedules. A second, minimal role on the subscription: key vault name checks and purging
#   deleted vaults (subscription-level operations). Never resource groups, never role assignments, no data actions.
# - Azure Policy on the group: only the configured region, sizes, pinned images, disk type and size, standard key vaults;
#   Linux VMs without SSH password login or data disks; no public IPs, no inbound allow rules, no peering, no subnet
#   with default outbound access.

locals {
  issuer_raw = data.terraform_remote_state.cluster_iam.outputs.oidc_endpoint_url
  issuer     = startswith(local.issuer_raw, "https://") ? local.issuer_raw : "https://${local.issuer_raw}"
  ns         = local.vm.provider.namespace

  vm_sizes   = values(local.vm.sizes)
  publishers = distinct([for i in values(local.vm.images) : i.publisher])
  offers     = distinct([for i in values(local.vm.images) : i.offer])
  skus       = distinct([for i in values(local.vm.images) : i.sku])
  versions   = distinct([for i in values(local.vm.images) : i.version])
}

# Every golden-path VM's resources live here, named per request. Not under group_prefix, so stack 35's resource group
# policy and the cluster's resource group admission policy don't apply, and no request can create or delete it.
resource "azurerm_resource_group" "vms" {
  name     = local.vm.resource_group
  location = local.azure.location
  tags     = local.tags
}

data "azurerm_resource_group" "identity" {
  name = local.azure.identity.resource_group
}

resource "azurerm_user_assigned_identity" "vm" {
  name                = local.vm.identity.name
  resource_group_name = data.azurerm_resource_group.identity.name
  location            = data.azurerm_resource_group.identity.location
  tags                = local.tags
}

# One credential per provider: each trusts exactly that provider's service account, for Azure's token-exchange audience.
# Azure refuses concurrent credential writes on one identity, so they are created one after another.
locals {
  fic = { for k, sa in local.vm.provider.service_accounts : k => {
    name    = "${local.cluster.cluster_name}-${sa}"
    subject = "system:serviceaccount:${local.ns}:${sa}"
  } }
}

resource "azurerm_federated_identity_credential" "compute" {
  name                      = local.fic.compute.name
  user_assigned_identity_id = azurerm_user_assigned_identity.vm.id
  issuer                    = local.issuer
  subject                   = local.fic.compute.subject
  audience                  = ["api://AzureADTokenExchange"]
}

resource "azurerm_federated_identity_credential" "network" {
  name                      = local.fic.network.name
  user_assigned_identity_id = azurerm_user_assigned_identity.vm.id
  issuer                    = local.issuer
  subject                   = local.fic.network.subject
  audience                  = ["api://AzureADTokenExchange"]
  depends_on                = [azurerm_federated_identity_credential.compute]
}

resource "azurerm_federated_identity_credential" "keyvault" {
  name                      = local.fic.keyvault.name
  user_assigned_identity_id = azurerm_user_assigned_identity.vm.id
  issuer                    = local.issuer
  subject                   = local.fic.keyvault.subject
  audience                  = ["api://AzureADTokenExchange"]
  depends_on                = [azurerm_federated_identity_credential.network]
}

resource "azurerm_federated_identity_credential" "devtestlab" {
  name                      = local.fic.devtestlab.name
  user_assigned_identity_id = azurerm_user_assigned_identity.vm.id
  issuer                    = local.issuer
  subject                   = local.fic.devtestlab.subject
  audience                  = ["api://AzureADTokenExchange"]
  depends_on                = [azurerm_federated_identity_credential.keyvault]
}

# On the VM group only. No Microsoft.Authorization (no role assignments), no resource group writes.
resource "azurerm_role_definition" "vm" {
  name        = "${local.vm.identity.name}-resources"
  scope       = azurerm_resource_group.vms.id
  description = "Crossplane (idp-rosa ${var.env}): golden-path VMs and their network, key vault and shutdown schedule, in ${local.vm.resource_group} only. Stack 37-azure-vm, ADR-0027."

  permissions {
    actions = [
      "Microsoft.Resources/subscriptions/resourceGroups/read",
      "Microsoft.Compute/virtualMachines/read",
      "Microsoft.Compute/virtualMachines/write",
      "Microsoft.Compute/virtualMachines/delete",
      "Microsoft.Compute/disks/read",
      "Microsoft.Compute/disks/delete",
      "Microsoft.Network/virtualNetworks/read",
      "Microsoft.Network/virtualNetworks/write",
      "Microsoft.Network/virtualNetworks/delete",
      "Microsoft.Network/virtualNetworks/subnets/read",
      "Microsoft.Network/virtualNetworks/subnets/write",
      "Microsoft.Network/virtualNetworks/subnets/delete",
      "Microsoft.Network/virtualNetworks/subnets/join/action",
      "Microsoft.Network/networkSecurityGroups/read",
      "Microsoft.Network/networkSecurityGroups/write",
      "Microsoft.Network/networkSecurityGroups/delete",
      "Microsoft.Network/networkSecurityGroups/join/action",
      "Microsoft.Network/networkInterfaces/read",
      "Microsoft.Network/networkInterfaces/write",
      "Microsoft.Network/networkInterfaces/delete",
      "Microsoft.Network/networkInterfaces/join/action",
      "Microsoft.KeyVault/vaults/read",
      "Microsoft.KeyVault/vaults/write",
      "Microsoft.KeyVault/vaults/delete",
      "Microsoft.KeyVault/vaults/accessPolicies/write",
      "Microsoft.DevTestLab/schedules/read",
      "Microsoft.DevTestLab/schedules/write",
      "Microsoft.DevTestLab/schedules/delete",
    ]
    not_actions = []
    # No data actions: the identity can't read or write secrets. (It can give itself an access policy on a vault in
    # this group: residual risk in ADR-0027.)
    data_actions = []
  }

  assignable_scopes = [azurerm_resource_group.vms.id]
}

resource "azurerm_role_assignment" "vm" {
  scope              = azurerm_resource_group.vms.id
  role_definition_id = azurerm_role_definition.vm.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.vm.principal_id
  principal_type     = "ServicePrincipal"
  description        = "Crossplane Azure VM providers (idp-rosa ${var.env}), ADR-0027"
}

# Key vault operations that only exist at subscription level: checking a name is free, and purging a deleted vault
# (the provider purges on delete, so a request's vault name doesn't stay reserved). The subscription has no other
# vaults today; this could purge one deleted later (residual risk in ADR-0027).
resource "azurerm_role_definition" "vault_names" {
  name        = "${local.vm.identity.name}-vault-names"
  scope       = data.azurerm_subscription.current.id
  description = "Crossplane (idp-rosa ${var.env}): key vault name checks and purge of deleted vaults. Stack 37-azure-vm, ADR-0027."

  permissions {
    actions = [
      "Microsoft.KeyVault/checkNameAvailability/read",
      "Microsoft.KeyVault/deletedVaults/read",
      "Microsoft.KeyVault/locations/deletedVaults/read",
      "Microsoft.KeyVault/locations/deletedVaults/purge/action",
      "Microsoft.KeyVault/locations/operationResults/read",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [data.azurerm_subscription.current.id]
}

resource "azurerm_role_assignment" "vault_names" {
  scope              = data.azurerm_subscription.current.id
  role_definition_id = azurerm_role_definition.vault_names.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.vm.principal_id
  principal_type     = "ServicePrincipal"
  description        = "Crossplane Azure VM providers (idp-rosa ${var.env}): vault names, ADR-0027"
}

# Guardrail for everything in the VM group. Deny applies to create and update, never to delete.
resource "azurerm_policy_definition" "vm" {
  name         = "${local.vm.identity.name}-guardrails"
  policy_type  = "Custom"
  mode         = "All"
  display_name = "idp-rosa ${var.env}: golden-path VMs use allowed sizes, images and disks, no public IPs, inbound rules or outbound internet"
  description  = "Stack 37-azure-vm, ADR-0027. Assigned to ${local.vm.resource_group}."

  policy_rule = jsonencode({
    if = {
      anyOf = [
        # Anything with a location: only the configured region.
        {
          allOf = [
            { field = "location", exists = "true" },
            { field = "location", notIn = [local.azure.location, "global"] },
          ]
        },
        # VMs: allowed sizes and pinned images, configured OS disk, no data disks, no SSH password login.
        {
          allOf = [
            { field = "type", equals = "Microsoft.Compute/virtualMachines" },
            {
              anyOf = [
                { field = "Microsoft.Compute/virtualMachines/sku.name", notIn = local.vm_sizes },
                { field = "Microsoft.Compute/imagePublisher", notIn = local.publishers },
                { field = "Microsoft.Compute/imageOffer", notIn = local.offers },
                { field = "Microsoft.Compute/imageSku", notIn = local.skus },
                { field = "Microsoft.Compute/imageVersion", notIn = local.versions },
                { field = "Microsoft.Compute/virtualMachines/osProfile.linuxConfiguration.disablePasswordAuthentication", notEquals = true },
                { field = "Microsoft.Compute/virtualMachines/storageProfile.osDisk.managedDisk.storageAccountType", notEquals = local.vm.disk_type },
                { field = "Microsoft.Compute/virtualMachines/storageProfile.osDisk.diskSizeGB", greater = local.vm.disk_gb.max },
                { count = { field = "Microsoft.Compute/virtualMachines/storageProfile.dataDisks[*]" }, greater = 0 },
              ]
            },
          ]
        },
        # Disks: only the configured type, within the size limit (disks bill by size tier).
        {
          allOf = [
            { field = "type", equals = "Microsoft.Compute/disks" },
            {
              anyOf = [
                { field = "Microsoft.Compute/disks/sku.name", notEquals = local.vm.disk_type },
                { field = "Microsoft.Compute/disks/diskSizeGB", greater = local.vm.disk_gb.max },
              ]
            },
          ]
        },
        # Key vaults: standard only (premium bills HSM operations), never opened to VM or template deployments.
        {
          allOf = [
            { field = "type", equals = "Microsoft.KeyVault/vaults" },
            {
              anyOf = [
                { field = "Microsoft.KeyVault/vaults/sku.name", notEquals = "standard" },
                { field = "Microsoft.KeyVault/vaults/enabledForDeployment", equals = true },
                { field = "Microsoft.KeyVault/vaults/enabledForTemplateDeployment", equals = true },
                { field = "Microsoft.KeyVault/vaults/enabledForDiskEncryption", equals = true },
              ]
            },
          ]
        },
        # No public IPs, and no peering (as its own resource or inside a network).
        { field = "type", in = ["Microsoft.Network/publicIPAddresses", "Microsoft.Network/virtualNetworks/virtualNetworkPeerings"] },
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/virtualNetworks" },
            { count = { field = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings[*]" }, greater = 0 },
          ]
        },
        # No subnet with default outbound access (on its own or inside a network).
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/virtualNetworks/subnets" },
            { field = "Microsoft.Network/virtualNetworks/subnets/defaultOutboundAccess", notEquals = false },
          ]
        },
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/virtualNetworks" },
            {
              count = {
                field = "Microsoft.Network/virtualNetworks/subnets[*]"
                where = { field = "Microsoft.Network/virtualNetworks/subnets[*].defaultOutboundAccess", notEquals = false }
              }
              greater = 0
            },
          ]
        },
        # No NIC with a public IP.
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/networkInterfaces" },
            {
              count = {
                field = "Microsoft.Network/networkInterfaces/ipconfigurations[*]"
                where = { field = "Microsoft.Network/networkInterfaces/ipconfigurations[*].publicIpAddress.id", exists = "true" }
              }
              greater = 0
            },
          ]
        },
        # No inbound allow rules, inside a network security group or as separate rules.
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/networkSecurityGroups" },
            {
              count = {
                field = "Microsoft.Network/networkSecurityGroups/securityRules[*]"
                where = {
                  allOf = [
                    { field = "Microsoft.Network/networkSecurityGroups/securityRules[*].direction", equals = "Inbound" },
                    { field = "Microsoft.Network/networkSecurityGroups/securityRules[*].access", equals = "Allow" },
                  ]
                }
              }
              greater = 0
            },
          ]
        },
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/networkSecurityGroups/securityRules" },
            { field = "Microsoft.Network/networkSecurityGroups/securityRules/direction", equals = "Inbound" },
            { field = "Microsoft.Network/networkSecurityGroups/securityRules/access", equals = "Allow" },
          ]
        },
      ]
    }
    then = { effect = "deny" }
  })
}

resource "azurerm_resource_group_policy_assignment" "vm" {
  name                 = "${local.vm.identity.name}-guardrails"
  resource_group_id    = azurerm_resource_group.vms.id
  policy_definition_id = azurerm_policy_definition.vm.id
  display_name         = azurerm_policy_definition.vm.display_name
  description          = "Stack 37-azure-vm, ADR-0027."
}

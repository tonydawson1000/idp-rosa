output "identity_name" {
  description = "Managed identity Crossplane's Azure provider signs in as (make gitops-up looks up its client ID)."
  value       = azurerm_user_assigned_identity.crossplane.name
}

output "identity_resource_group" {
  description = "Resource group that holds both managed identities, under one delete lock."
  value       = azurerm_resource_group.identity.name
}

output "federated_subject" {
  description = "The only Kubernetes service account the resource group identity trusts."
  value       = azurerm_federated_identity_credential.crossplane.subject
}

output "federated_issuer" {
  description = "The OIDC issuer both identities trust (stack 030's managed OIDC config, with its https:// scheme)."
  value       = local.issuer
}

output "group_prefix" {
  description = "Prefix every Crossplane resource group name starts with."
  value       = local.azure.group_prefix
}

output "vm_resource_group" {
  description = "Resource group every golden-path VM's resources live in; the VM identity's role is assigned on it only."
  value       = azurerm_resource_group.vms.name
}

output "vm_identity_name" {
  description = "Managed identity the Azure VM providers sign in as (make gitops-up looks up its client ID)."
  value       = azurerm_user_assigned_identity.vm.name
}

output "vm_federated_subjects" {
  description = "The VM provider service accounts the VM identity trusts, one federated credential each."
  value = sort([
    azurerm_federated_identity_credential.compute.subject,
    azurerm_federated_identity_credential.network.subject,
    azurerm_federated_identity_credential.keyvault.subject,
    azurerm_federated_identity_credential.devtestlab.subject,
  ])
}

output "vm_role_name" {
  description = "Custom role assigned to the VM identity on the VM resource group."
  value       = azurerm_role_definition.vm.name
}

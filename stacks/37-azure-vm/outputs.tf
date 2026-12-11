output "resource_group" {
  description = "Resource group every golden-path VM's resources live in; the VM identity's role is assigned on it only."
  value       = azurerm_resource_group.vms.name
}

output "identity_name" {
  description = "Managed identity the Azure VM providers sign in as (make gitops-up looks up its client ID)."
  value       = azurerm_user_assigned_identity.vm.name
}

output "federated_subjects" {
  description = "The provider service accounts the identity trusts, one federated credential each."
  value = sort([
    azurerm_federated_identity_credential.compute.subject,
    azurerm_federated_identity_credential.network.subject,
    azurerm_federated_identity_credential.keyvault.subject,
    azurerm_federated_identity_credential.devtestlab.subject,
  ])
}

output "role_name" {
  description = "Custom role assigned to the identity at subscription scope."
  value       = azurerm_role_definition.vm.name
}

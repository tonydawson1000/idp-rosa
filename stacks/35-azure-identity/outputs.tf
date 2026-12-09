output "identity_name" {
  description = "Managed identity Crossplane's Azure provider signs in as (make gitops-up looks up its client ID)."
  value       = azurerm_user_assigned_identity.crossplane.name
}

output "identity_resource_group" {
  description = "Resource group that holds the identity."
  value       = azurerm_resource_group.identity.name
}

output "federated_subject" {
  description = "The only Kubernetes service account the identity trusts."
  value       = azurerm_federated_identity_credential.crossplane.subject
}

output "federated_issuer" {
  description = "The OIDC issuer the identity trusts (stack 30's managed OIDC config, with its https:// scheme)."
  value       = azurerm_federated_identity_credential.crossplane.issuer
}

output "group_prefix" {
  description = "Prefix every Crossplane resource group name starts with."
  value       = local.azure.group_prefix
}

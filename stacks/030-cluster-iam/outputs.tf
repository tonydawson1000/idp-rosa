output "oidc_config_id" {
  description = "Red Hat OIDC config id (consumed by 500-cluster)."
  value       = module.oidc.oidc_config_id
}

output "oidc_endpoint_url" {
  description = "OIDC issuer URL."
  value       = module.oidc.oidc_endpoint_url
}

output "operator_role_prefix" {
  description = "Operator role prefix (consumed by 500-cluster)."
  value       = module.operator_roles.operator_role_prefix
}

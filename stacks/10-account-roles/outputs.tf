output "account_role_prefix" {
  description = "Prefix of the ROSA HCP account roles (consumed by 40-cluster)."
  value       = module.account_roles.account_role_prefix
}

output "account_roles_arn" {
  description = "Map of ROSA HCP account role ARNs."
  value       = module.account_roles.account_roles_arn
}

output "path" {
  description = "IAM path of the account roles."
  value       = module.account_roles.path
}

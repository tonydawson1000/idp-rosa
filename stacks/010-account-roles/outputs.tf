output "account_role_prefix" {
  description = "Prefix of the ROSA HCP account roles (consumed by 500-cluster)."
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

output "s3_account_public_access_block" {
  description = "Whether account-wide S3 Block Public Access is managed (on) by this stack."
  value       = length(aws_s3_account_public_access_block.this) > 0
}

output "access_analyzer_name" {
  description = "Name of the external-access IAM Access Analyzer, or null when it is turned off."
  value       = one(aws_accessanalyzer_analyzer.external_access[*].analyzer_name)
}

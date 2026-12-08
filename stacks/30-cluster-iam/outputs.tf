output "oidc_config_id" {
  description = "Red Hat OIDC config id (consumed by 40-cluster)."
  value       = module.oidc.oidc_config_id
}

output "oidc_endpoint_url" {
  description = "OIDC issuer URL."
  value       = module.oidc.oidc_endpoint_url
}

output "operator_role_prefix" {
  description = "Operator role prefix (consumed by 40-cluster)."
  value       = module.operator_roles.operator_role_prefix
}

output "crossplane_role_name" {
  description = "IAM role Crossplane's S3 provider assumes (make gitops-up builds the ARN), or null when not configured."
  value       = one(aws_iam_role.crossplane[*].name)
}

output "crossplane_bucket_prefix" {
  description = "Prefix every Crossplane bucket name starts with, or null when not configured."
  value       = local.crossplane_enabled ? local.crossplane.bucket_prefix : null
}

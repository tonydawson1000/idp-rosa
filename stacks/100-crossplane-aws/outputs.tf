output "provider_role_names" {
  description = "IAM roles the EC2 and Secrets Manager providers assume (make gitops-up builds their ARNs)."
  value       = { for k, r in aws_iam_role.provider : k => r.name }
}

output "vm_instance_profile" {
  description = "Instance profile every golden-path VM runs with."
  value       = aws_iam_instance_profile.vm.name
}

output "crossplane_role_name" {
  description = "IAM role Crossplane's S3 provider assumes (make gitops-up builds the ARN), or null when not configured."
  value       = one(aws_iam_role.crossplane[*].name)
}

output "crossplane_bucket_prefix" {
  description = "Prefix every Crossplane bucket name starts with, or null when not configured."
  value       = local.crossplane_enabled ? local.crossplane.bucket_prefix : null
}

output "provider_role_names" {
  description = "IAM roles the EC2 and Secrets Manager providers assume (make gitops-up builds their ARNs)."
  value       = { for k, r in aws_iam_role.provider : k => r.name }
}

output "vm_instance_profile" {
  description = "Instance profile every golden-path VM runs with."
  value       = aws_iam_instance_profile.vm.name
}

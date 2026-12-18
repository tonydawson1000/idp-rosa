output "cluster_id" {
  description = "OCM cluster id."
  value       = module.cluster.cluster_id
}

output "cluster_api_url" {
  description = "OpenShift API URL (for `oc login`)."
  value       = module.cluster.cluster_api_url
}

output "cluster_console_url" {
  description = "OpenShift web console URL."
  value       = module.cluster.cluster_console_url
}

output "cluster_version" {
  description = "Current OpenShift version."
  value       = module.cluster.cluster_current_version
}

output "admin_secret_name" {
  description = "Secrets Manager secret holding the cluster-admin credentials (null if admin.create=false)."
  value       = local.cluster.admin.create ? aws_secretsmanager_secret.admin[0].name : null
}

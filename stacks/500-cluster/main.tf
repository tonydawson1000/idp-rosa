# The ROSA HCP cluster: the ONLY layer destroyed and recreated daily (ADR-0004).
locals {
  network     = data.terraform_remote_state.network.outputs
  cluster_iam = data.terraform_remote_state.cluster_iam.outputs
  roles       = data.terraform_remote_state.account_roles.outputs
}

# htpasswd cluster-admin password (ADR-0008). Lives in encrypted remote state and Secrets Manager only.
resource "random_password" "admin" {
  count = local.cluster.admin.create ? 1 : 0

  length           = 24
  special          = true
  override_special = "-_.+="
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 1
}

module "cluster" {
  source  = "terraform-redhat/rosa-hcp/rhcs//modules/rosa-cluster-hcp"
  version = "1.7.7"

  cluster_name          = local.cluster.cluster_name
  openshift_version     = local.cluster.openshift_version
  version_channel_group = local.cluster.channel_group
  aws_region            = local.account.region

  # Identity from lower layers
  account_role_prefix  = local.roles.account_role_prefix
  oidc_config_id       = local.cluster_iam.oidc_config_id
  operator_role_prefix = local.cluster_iam.operator_role_prefix

  # Networking from 020-network: public cluster => private + public subnets
  private                = false
  aws_subnet_ids         = concat(local.network.private_subnet_ids, local.network.public_subnet_ids)
  aws_availability_zones = local.network.availability_zones
  machine_cidr           = local.network.vpc_cidr
  pod_cidr               = local.cluster.networking.pod_cidr
  service_cidr           = local.cluster.networking.service_cidr
  host_prefix            = local.cluster.networking.host_prefix

  # Default worker pool(s)
  compute_machine_type = local.cluster.compute.machine_type
  replicas             = local.cluster.compute.replicas
  worker_disk_size     = local.cluster.compute.disk_size_gib

  # htpasswd cluster-admin
  create_admin_user                   = local.cluster.admin.create
  admin_credentials_username          = local.cluster.admin.create ? local.cluster.admin.username : null
  admin_credentials_password          = local.cluster.admin.create ? random_password.admin[0].result : null
  wait_for_create_complete            = true
  wait_for_std_compute_nodes_complete = true

  # Daily destroy/recreate must not be blocked.
  delete_protection = false

  tags = local.tags

  depends_on = [terraform_data.config_guard]
}

# Extra autoscaling pools (ADR-0016). Single-AZ: pinned to the first AZ's private subnet.
module "machine_pools" {
  source  = "terraform-redhat/rosa-hcp/rhcs//modules/machine-pool"
  version = "1.7.7"

  for_each = { for p in local.cluster.machine_pools : p.name => p }

  name              = each.key
  cluster_id        = module.cluster.cluster_id
  openshift_version = local.cluster.openshift_version
  subnet_id         = local.network.private_subnet_ids[0]

  aws_node_pool = {
    instance_type      = each.value.machine_type
    tags               = local.tags
    use_spot_instances = try(each.value.spot, false)
  }

  autoscaling = {
    enabled      = true
    min_replicas = each.value.min_replicas
    max_replicas = each.value.max_replicas
  }

  labels = try(each.value.labels, {})
  taints = [
    for t in try(each.value.taints, []) : {
      key           = t.key
      value         = t.value
      schedule_type = t.effect
    }
  ]

  # Don't let pool deletion order block the daily cluster destroy.
  ignore_deletion_error = true
}

# Accepted risk (ADR-0008): encrypted with the AWS-managed Secrets Manager key, not a customer-managed key.
# Sandbox-only credential, recreated daily; access is controlled by IAM. Revisit with the SSO identity provider.
#trivy:ignore:AWS-0098
resource "aws_secretsmanager_secret" "admin" {
  count = local.cluster.admin.create ? 1 : 0

  name        = "${local.account.project}/${var.env}/${local.cluster.cluster_name}/cluster-admin"
  description = "htpasswd cluster-admin credentials for ROSA cluster ${local.cluster.cluster_name} (managed by Terraform, 500-cluster)."

  # Cluster is recreated daily; allow the same secret name to be recreated immediately.
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "admin" {
  count = local.cluster.admin.create ? 1 : 0

  secret_id = aws_secretsmanager_secret.admin[0].id
  secret_string = jsonencode({
    username    = local.cluster.admin.username
    password    = random_password.admin[0].result
    api_url     = module.cluster.cluster_api_url
    console_url = module.cluster.cluster_console_url
  })
}

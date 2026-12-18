# Per-cluster identity that persists across the daily cluster destroy/recreate (ADR-0004):
# a Red Hat-managed OIDC config + IAM OIDC provider, and the operator roles trusted by it.
module "oidc" {
  source  = "terraform-redhat/rosa-hcp/rhcs//modules/oidc-config-and-provider"
  version = "1.7.7"

  managed = true
  tags    = local.tags
}

module "operator_roles" {
  source  = "terraform-redhat/rosa-hcp/rhcs//modules/operator-roles"
  version = "1.7.7"

  operator_role_prefix = local.cluster.operator_roles.prefix
  oidc_endpoint_url    = module.oidc.oidc_endpoint_url
  tags                 = local.tags
}

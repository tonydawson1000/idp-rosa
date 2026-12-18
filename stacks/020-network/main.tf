# VPC for ROSA HCP. Public cluster => needs public + private subnets in each AZ.
# Module choice (vs the upstream rosa-hcp `vpc` submodule) is recorded in ADR-0010.
# trivy AWS-0178 is a false positive here: flow logs ARE enabled, but via config/<env>/network.yaml (flow_logs.enabled),
# which trivy cannot read from outside the stack directory, so it evaluates the flag as unknown/false.
# Verified by scanning with the flag hard-coded to true (no finding). Disabling flow logs is a per-environment config choice.
#trivy:ignore:AWS-0178
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.9.0"

  name = local.network.name
  cidr = local.network.vpc_cidr
  azs  = local.network.availability_zones

  private_subnets = local.network.private_subnet_cidrs
  public_subnets  = local.network.public_subnet_cidrs

  enable_nat_gateway     = true
  single_nat_gateway     = local.network.single_nat_gateway
  one_nat_gateway_per_az = !local.network.single_nat_gateway

  enable_dns_hostnames = true
  enable_dns_support   = true

  # VPC flow logs (config: flow_logs). The CloudWatch log group uses the default AWS-owned encryption.
  enable_flow_log                                 = local.network.flow_logs.enabled
  flow_log_destination_type                       = "cloud-watch-logs"
  create_flow_log_cloudwatch_log_group            = local.network.flow_logs.enabled
  create_flow_log_cloudwatch_iam_role             = local.network.flow_logs.enabled
  flow_log_traffic_type                           = local.network.flow_logs.traffic_type
  flow_log_cloudwatch_log_group_retention_in_days = local.network.flow_logs.retention_days
  flow_log_max_aggregation_interval               = 600
  # Only VPC Flow Logs acting for this account may assume the role (confused-deputy protection).
  flow_log_cloudwatch_iam_role_conditions = [{
    test     = "StringEquals"
    variable = "aws:SourceAccount"
    values   = [data.aws_caller_identity.current.account_id]
  }]

  # Subnet role tags used by OpenShift ingress to place load balancers.
  public_subnet_tags  = { "kubernetes.io/role/elb" = "1" }
  private_subnet_tags = { "kubernetes.io/role/internal-elb" = "1" }

  depends_on = [terraform_data.config_guard]
}

data "aws_caller_identity" "current" {}

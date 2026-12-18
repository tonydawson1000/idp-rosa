# All settings come from config/ (ADR-0006). Do not hard-code values here.
variable "env" {
  description = "Environment name; selects config/<env>/. Set by the Makefile (TF_VAR_env)."
  type        = string
}

variable "state_bucket" {
  description = "Remote state bucket, used to read lower layers. Set by the Makefile (TF_VAR_state_bucket)."
  type        = string
}

locals {
  config_dir = "${path.root}/../../config"
  account    = yamldecode(file("${local.config_dir}/account.yaml"))
  cluster    = yamldecode(file("${local.config_dir}/${var.env}/cluster.yaml"))
  net_config = yamldecode(file("${local.config_dir}/${var.env}/network.yaml"))

  tags = merge(local.account.tags, try(local.cluster.tags, {}), {
    env     = var.env
    cluster = local.cluster.cluster_name
    stack   = "500-cluster"
  })
}

locals {
  # CIDR overlap check without a CIDR library: convert each range to [start, end] integers and
  # compare. Two ranges overlap iff a.start <= b.end && b.start <= a.end.
  cidr_ranges = {
    for k, c in {
      pod     = local.cluster.networking.pod_cidr
      service = local.cluster.networking.service_cidr
      machine = local.net_config.vpc_cidr
      } : k => {
      start = sum([for i, o in split(".", cidrhost(c, 0)) : tonumber(o) * pow(256, 3 - i)])
      end   = sum([for i, o in split(".", cidrhost(c, 0)) : tonumber(o) * pow(256, 3 - i)]) + pow(2, 32 - tonumber(split("/", c)[1])) - 1
    }
  }

  # Ranges the cluster networks must never overlap: the ROSA CLI's default machine CIDR (anything built with the CLI's
  # defaults lands there), the ROSA/OVN defaults, and addresses ROSA or OVN-Kubernetes reserve (ADR-0015, ADR-0031).
  reserved_cidrs = [
    "10.0.0.0/16",    # ROSA CLI default machine CIDR
    "172.30.0.0/16",  # default service CIDR
    "10.128.0.0/14",  # default pod CIDR
    "172.20.0.1/32",  # reserved (in-cluster DNS / OVN)
    "100.64.0.0/16",  # OVN-Kubernetes internal
    "100.88.0.0/16",  # OVN-Kubernetes internal
    "169.254.0.0/17", # link-local
  ]
  reserved_ranges = [
    for c in local.reserved_cidrs : {
      cidr  = c
      start = sum([for i, o in split(".", cidrhost(c, 0)) : tonumber(o) * pow(256, 3 - i)])
      end   = sum([for i, o in split(".", cidrhost(c, 0)) : tonumber(o) * pow(256, 3 - i)]) + pow(2, 32 - tonumber(split("/", c)[1])) - 1
    }
  ]

  # Names of overlapping pairs among pod/service/machine, and of cluster networks hitting a reserved range.
  cidr_pair_overlaps = [
    for p in [["pod", "service"], ["pod", "machine"], ["service", "machine"]] : "${p[0]}/${p[1]}"
    if local.cidr_ranges[p[0]].start <= local.cidr_ranges[p[1]].end && local.cidr_ranges[p[1]].start <= local.cidr_ranges[p[0]].end
  ]
  cidr_reserved_overlaps = flatten([
    for k, r in local.cidr_ranges : [
      for x in local.reserved_ranges : "${k} vs ${x.cidr}" if r.start <= x.end && x.start <= r.end
    ]
  ])

  pool_names = [for p in local.cluster.machine_pools : p.name]
}

provider "aws" {
  region = local.account.region
  default_tags {
    tags = local.tags
  }
}

# Authenticates with RHCS_CLIENT_ID / RHCS_CLIENT_SECRET (Red Hat service account) from the environment.
provider "rhcs" {}

resource "terraform_data" "config_guard" {
  lifecycle {
    precondition {
      condition     = local.cluster.openshift_version != null
      error_message = "config/${var.env}/cluster.yaml: openshift_version is REQUIRED (see `rosa list versions --hosted-cp`)."
    }
    precondition {
      condition     = local.cluster.compute.machine_type != null
      error_message = "config/${var.env}/cluster.yaml: compute.machine_type is REQUIRED (see `rosa list instance-types --hosted-cp`)."
    }
    precondition {
      condition     = length(local.cidr_pair_overlaps) == 0
      error_message = "config/${var.env}/cluster.yaml networking and config/${var.env}/network.yaml vpc_cidr overlap each other: ${join(", ", local.cidr_pair_overlaps)}. Pick non-overlapping slots from ADR-0015."
    }
    precondition {
      condition     = length(local.cidr_reserved_overlaps) == 0
      error_message = "config/${var.env}/cluster.yaml networking / network.yaml vpc_cidr overlap a reserved range (ROSA CLI and ROSA defaults, OVN): ${join(", ", local.cidr_reserved_overlaps)}. See ADR-0015."
    }
    precondition {
      condition     = local.cluster.compute.replicas >= 2
      error_message = "config/${var.env}/cluster.yaml: compute.replicas must be >= 2 (ROSA HCP default pool minimum)."
    }
    precondition {
      condition     = length(local.pool_names) == length(distinct(local.pool_names))
      error_message = "config/${var.env}/cluster.yaml: machine_pools[].name values must be unique."
    }
    precondition {
      condition     = alltrue([for p in local.cluster.machine_pools : p.min_replicas <= p.max_replicas])
      error_message = "config/${var.env}/cluster.yaml: every machine_pools[] entry needs min_replicas <= max_replicas."
    }
  }
}

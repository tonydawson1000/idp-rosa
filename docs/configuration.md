# Configuration reference

All configuration is YAML under `config/`, validated against JSON Schemas in `config/schema/` by
pre-commit, and read by Terraform with `yamldecode` ([ADR-0006](adr/0006-yaml-config-as-code.md)).
Secrets are **never** stored here.

Values marked `# REQUIRED` in the files must be set before the stack that uses them is applied.
`make preflight` lists any that are missing; Terraform also refuses to plan without them.

## `config/account.yaml` (all environments)

| Key | Used by | Meaning |
|---|---|---|
| `project` | all | Name used in state keys, secret names, budget name and the `project` tag |
| `region` | all | AWS region for every stack |
| `state.bucket_prefix` | 00, tf.sh | State bucket is `<prefix>-<aws-account-id>` |
| `state.noncurrent_version_retention_days` | 00 | How long old state versions are kept |
| `state.access_log_retention_days` | 00 | How long state-bucket access logs are kept (in `<bucket>-access-logs`) |
| `account_roles.prefix` | 010 | Prefix for HCP account roles. Must not be `ManagedOpenShift` |
| `budget.monthly_limit_usd` | 010 | Account-wide monthly budget (USD) ([ADR-0017](adr/0017-budget-alerting.md)) |
| `budget.alert_thresholds_percent` | 010 | Percentages of the budget, on **actual** spend, that trigger an email |
| `budget.forecast_alert_percent` | 010 | Email when the month-end **forecast** exceeds this percentage (`null` disables it) |
| `budget.include_credits` | 010 | `false` (default) measures gross usage before credits and refunds, so credits can't hide real spend |
| `guardrails.s3_block_public_access` | 010 | Account-wide S3 Block Public Access, all four settings. Affects every bucket in the account: check first. `false` (or destroying stack 010) removes it from the account ([ADR-0024](adr/0024-account-guardrails-and-bucket-cost-visibility.md)) |
| `guardrails.access_analyzer` | 010 | IAM Access Analyzer, external-access type (free), in `region`: reports anything shared outside the account |
| `tags.*` | all | Default tags on every AWS resource. `owner` and `cost-center` are required |

## `config/<env>/network.yaml`

| Key | Meaning |
|---|---|
| `name` | VPC name |
| `vpc_cidr` | VPC CIDR; also used as the cluster machine CIDR. Fixed after creation. Take it from the [address plan](adr/0015-network-address-plan.md) (sandbox: `10.67.0.0/20`); never `10.0.0.0/16` |
| `availability_zones` | AZs to use (must be in `region`) |
| `private_subnet_cidrs` / `public_subnet_cidrs` | One CIDR per AZ, same order as `availability_zones`. Use the subnet layout in ADR-0015 (private `/22`, public `/24`) |
| `single_nat_gateway` | `true` = one shared NAT (cheapest); `false` = one per AZ |
| `flow_logs.enabled` | VPC flow logs to CloudWatch Logs (log group and IAM role created by the VPC module) |
| `flow_logs.traffic_type` | `ALL`, `ACCEPT` or `REJECT` (`REJECT` is cheapest; `ALL` is needed for full troubleshooting) |
| `flow_logs.retention_days` | CloudWatch retention; must be a value CloudWatch accepts (1, 3, 5, 7, 14, 30, ...) |
| `tags` | Extra tags for network resources |

## `config/<env>/cluster.yaml`

| Key | Stack | Meaning |
|---|---|---|
| `cluster_name` | 30, 40 | ROSA cluster name |
| `openshift_version` | 500 | Exact version; list with `rosa list versions --hosted-cp` |
| `channel_group` | 500 | `stable`, `fast`, `candidate` or `eus` |
| `operator_roles.prefix` | 30, 40 | Prefix for this cluster's operator roles |
| `networking.pod_cidr` | 500 | Pod CIDR, unique per cluster from the [address plan](adr/0015-network-address-plan.md). Required; fixed at install |
| `networking.service_cidr` | 500 | Service CIDR, unique per cluster from the address plan. Required; fixed at install |
| `networking.host_prefix` | 500 | Per-node pod subnet size, integer 23 to 26 (`23` gives each node a `/23`) |
| `compute.machine_type` | 500 | Worker instance type for the default pool; list with `rosa list instance-types --hosted-cp`. See [ADR-0016](adr/0016-cluster-sizing-and-cost.md) |
| `compute.replicas` | 500 | Worker count for the default machine pool (minimum 2) |
| `compute.disk_size_gib` | 500 | Root disk of the default pool in GiB (integer, schema minimum 75). The schema minimum is conservative; the real HCP minimum is unverified (ADR-0016). Treat as install-time |
| `machine_pools` | 500 | List of extra autoscaling pools; `[]` for none (required key) |
| `machine_pools[].name` | 500 | Pool name, up to 15 characters, lower-case alphanumerics and `-`; unique |
| `machine_pools[].machine_type` | 500 | Instance type for the pool |
| `machine_pools[].min_replicas` / `max_replicas` | 500 | Autoscaling bounds; `0 <= min <= max`, `max >= 1` |
| `machine_pools[].taints` | 500 | Optional list of `{key, value, effect}`; effect is `NoSchedule`, `PreferNoSchedule` or `NoExecute` |
| `machine_pools[].labels` | 500 | Optional map of node labels |
| `machine_pools[].spot` | 500 | Optional; `true` uses Spot instances (default `false`) |
| `admin.create` | 500 | Create an htpasswd `cluster-admin` user |
| `admin.username` | 500 | Its username |
| `tags` | 500 | Extra tags (e.g. `ttl: daily`) |

## `config/<env>/gitops.yaml`

Read by `scripts/gitops.sh` (`make gitops-up`, `gitops-down`, `gitops-status`), not by Terraform
([ADR-0020](adr/0020-gitops-bootstrap.md)). The cluster is `cluster_name` from `cluster.yaml`.

| Key | Meaning |
|---|---|
| `bootstrap.repo_url` | HTTPS URL of the `idp-gitops` repository |
| `bootstrap.revision` | Full 40-character commit SHA of `idp-gitops` to apply. Tags and branches are refused. Move it in a pull request to roll out a bootstrap change, such as an operator upgrade. `GITOPS_REVISION=<sha>` overrides it for one run; the commit must be on `main` unless `ALLOW_UNMERGED=yes` (testing a branch) |
| `bootstrap.path` | Folder holding `operator/` (phase 1), `argocd/` (phase 2) and, optionally, `crossplane/` (phase 3, Crossplane's runtime configuration with the AWS role filled in from `crossplane.yaml`), e.g. `bootstrap/idp-sandbox` |

The operator version (channel and exact version) is pinned in the `idp-gitops` manifests, not here, so the pin
reaches the cluster only when `bootstrap.revision` moves.

## `config/<env>/crossplane.yaml`

Crossplane's AWS identity ([ADR-0022](adr/0022-crossplane-install-provider-and-aws-identity.md),
[ADR-0023](adr/0023-argocd-aggregated-rights-admission-guardrail-and-derived-role-arn.md)). Optional: an environment
without this file gets no Crossplane role. Read by stack 100 and by `make gitops-up`.

| Key | Used by | Meaning |
|---|---|---|
| `role_name` | 30, gitops-up | IAM role the S3 provider assumes through the cluster's OIDC provider. `gitops-up` builds its ARN from the logged-in account, so no account id is stored |
| `bucket_prefix` | 030 | Every Crossplane bucket name starts with `<bucket_prefix>-`; the role can reach no other bucket. Must start with `mlz-idp-` and must not overlap `state.bucket_prefix`. No environment's prefix may be a prefix of another's; the role is also limited to buckets in this account |
| `provider.namespace` | 30, gitops-up | Namespace Crossplane runs in (`crossplane-system`) |
| `provider.service_account` | 30, gitops-up | The S3 provider's fixed service account; the role trusts exactly this one. Must match the provider's `DeploymentRuntimeConfig` in `idp-gitops` |

## `config/<env>/azure.yaml`

Crossplane's Azure identity ([ADR-0025](adr/0025-azure-resource-groups-through-crossplane-with-workload-identity.md)).
Read by stack 110 and by `make gitops-up`. Subscription and tenant IDs are never stored here.

| Key | Used by | Meaning |
|---|---|---|
| `subscription_name` | 35, gitops-up | Display name of the Azure subscription; any other subscription selected by `ARM_SUBSCRIPTION_ID` is refused |
| `location` | 35 | Region of the identity and, enforced by Azure Policy, of every Crossplane resource group |
| `identity.name` | 35, gitops-up | Managed identity the Azure provider signs in as; `gitops-up` looks up its client ID by this name |
| `identity.resource_group` | 35 | Group that holds the identity. Must not start with `group_prefix` |
| `group_prefix` | 35 | Every Crossplane resource group is named `<group_prefix>-<team>-<request>`; Azure Policy denies Crossplane-tagged groups outside it. Must start with `mlz-idp-` |
| `required_tags` | 35 | Tag keys every Crossplane resource group must carry |
| `provider.namespace` | 35, gitops-up | Namespace Crossplane runs in (`crossplane-system`) |
| `provider.service_account` | 35, gitops-up | The Azure provider's fixed service account; the federated credential trusts exactly this one. Must match its `DeploymentRuntimeConfig` in `idp-gitops` |

## `config/<env>/aws-vm.yaml`

The AWS virtual machine golden path ([ADR-0026](adr/0026-aws-virtual-machines-through-a-crossplane-golden-path.md)).
Read by stack 100 and by `make gitops-up`. The API and its template are in the `idp-gitops` repository; IAM refuses
any size, image or disk the file doesn't allow.

| Key | Used by | Meaning |
|---|---|---|
| `roles.ec2_provider` | 36, gitops-up | IAM role the EC2 provider assumes |
| `roles.secrets_provider` | 36, gitops-up | IAM role the Secrets Manager provider assumes |
| `roles.vm_instance` | 36, gitops-up | IAM role and instance profile every VM runs as (Session Manager, write its admin secret) |
| `provider.namespace` | 36, gitops-up | Namespace Crossplane runs in (`crossplane-system`) |
| `provider.ec2_service_account`, `provider.secrets_service_account` | 36, gitops-up | The providers' fixed service accounts, each trusted exactly by its role. Must match their `DeploymentRuntimeConfig`s in `idp-gitops` |
| `sizes` | 36, gitops-up | Named size → instance type. IAM allows only these types |
| `disk_gb.min`, `disk_gb.max` | 36, gitops-up | Root disk limits in GiB; IAM refuses a larger volume |
| `images` | 36, gitops-up | Image key → AMI ID in the account region. IAM allows only these AMIs |
| `secret_prefix` | 36, gitops-up | Admin secrets are `<secret_prefix>/<namespace>/<name>/admin`; must be `idp/<env>/vm` |

## `config/<env>/azure-vm.yaml`

The Azure virtual machine golden path ([ADR-0027](adr/0027-azure-virtual-machines-through-a-crossplane-golden-path.md)).
Read by stack 110 and by `make gitops-up`. The subscription, region and identity resource group come from
`config/<env>/azure.yaml`. Azure Policy refuses any size, image or disk the file doesn't allow.

| Key | Used by | Meaning |
|---|---|---|
| `identity.name` | 37, gitops-up | Managed identity the VM providers sign in as, in `azure.yaml`'s `identity.resource_group` |
| `resource_group` | 37, gitops-up | Resource group every golden-path VM's resources live in (named per request). The VM identity's role and the policy are assigned on this group only. Must not start with `group_prefix` |
| `provider_config` | gitops-up | Crossplane `ClusterProviderConfig` the VM providers use (`vm`; the resource group identity keeps `default`) |
| `provider.namespace`, `provider.service_accounts` | 37, gitops-up | The four providers' fixed service accounts (compute, network, keyvault, devtestlab), one federated credential each. Must match their `DeploymentRuntimeConfig`s in `idp-gitops` |
| `sizes` | 37, gitops-up | Named size → Azure VM size. Azure Policy allows only these |
| `disk_gb.min`, `disk_gb.max`, `disk_type` | 37, gitops-up | OS disk limits in GiB (the image needs at least 30; up to 32 stays in the cheapest disk tier) and disk type. Azure Policy allows only these |
| `images` | 37, gitops-up | Image key → marketplace image (publisher, offer, SKU, pinned version). Azure Policy allows only these publishers and offers |
| `network.address_space` | gitops-up | Each VM's own virtual network (no peering, so the same range for every VM) |
| `shutdown.time`, `shutdown.timezone` | gitops-up | Daily shutdown (deallocate) of every VM, `HHMM` and a Windows time zone name |
| `admin_ssh_public_key` | gitops-up | Public key Azure requires for the admin user; its private key was discarded when it was made |
| `secret_readers` | gitops-up | Who may read VM admin passwords: `signed-in-user` (whoever runs `gitops-up`, looked up then, never in git) |

## Secrets and credentials (environment only)

| Variable | Purpose |
|---|---|
| `AWS_PROFILE` | AWS credentials for Terraform and the AWS CLI |
| `RHCS_CLIENT_ID` / `RHCS_CLIENT_SECRET` | Red Hat service account for the RHCS Terraform provider |
| `TF_VAR_budget_alert_emails` | Budget alert recipients as a JSON list, e.g. `'["team@example.com"]'`. Kept out of git: treat the repo as readable by anyone. Needed for `010-account-roles` |
| `ARM_SUBSCRIPTION_ID` | The Azure subscription for stack 110 and `gitops-up` (ADR-0025). Sign in with `az login`; the name of the subscription must match `subscription_name` in `config/<env>/azure.yaml` |

## Network guards

Stack 500 fails at plan (`terraform_data.config_guard`) if the pod, service and machine (VPC) CIDRs overlap each
other, or overlap `10.0.0.0/16` (the ROSA CLI's default machine CIDR), `172.30.0.0/16` and `10.128.0.0/14` (ROSA defaults), `100.64.0.0/16`,
`100.88.0.0/16`, `169.254.0.0/17` or contain `172.20.0.1`. It also checks machine pool bounds, unique pool names
and `compute.replicas >= 2`.

## Adding an environment

1. Copy `config/sandbox/` to `config/<new-env>/`, change names and the operator role prefix, and take the VPC, pod
   and service CIDRs from the next free slot in the [address plan](adr/0015-network-address-plan.md).
2. `make foundation-up ENV=<new-env>` (10 is shared and will show no changes), then `make cluster-up ENV=<new-env>`.

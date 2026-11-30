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
| `account_roles.prefix` | 10 | Prefix for HCP account roles. Must not be `ManagedOpenShift` |
| `budget.monthly_limit_usd` | 10 | Account-wide monthly budget (USD) |
| `budget.alert_thresholds_percent` | 10 | Percentages of the budget that trigger an email |
| `budget.alert_emails` | 10 | Recipients of budget alerts |
| `tags.*` | all | Default tags on every AWS resource. `owner` and `cost-center` are required |

## `config/<env>/network.yaml`

| Key | Meaning |
|---|---|
| `name` | VPC name |
| `vpc_cidr` | VPC CIDR; also used as the cluster machine CIDR |
| `availability_zones` | AZs to use (must be in `region`) |
| `private_subnet_cidrs` / `public_subnet_cidrs` | One CIDR per AZ, same order as `availability_zones` |
| `single_nat_gateway` | `true` = one shared NAT (cheapest); `false` = one per AZ |
| `flow_logs.enabled` | VPC flow logs to CloudWatch Logs (log group and IAM role created by the VPC module) |
| `flow_logs.traffic_type` | `ALL`, `ACCEPT` or `REJECT` (`REJECT` is cheapest; `ALL` is needed for full troubleshooting) |
| `flow_logs.retention_days` | CloudWatch retention; must be a value CloudWatch accepts (1, 3, 5, 7, 14, 30, ...) |
| `tags` | Extra tags for network resources |

## `config/<env>/cluster.yaml`

| Key | Stack | Meaning |
|---|---|---|
| `cluster_name` | 30, 40 | ROSA cluster name |
| `openshift_version` | 40 | Exact version; list with `rosa list versions --hosted-cp` |
| `channel_group` | 40 | `stable`, `fast`, `candidate` or `eus` |
| `operator_roles.prefix` | 30, 40 | Prefix for this cluster's operator roles |
| `compute.machine_type` | 40 | Worker instance type; list with `rosa list instance-types --hosted-cp` |
| `compute.replicas` | 40 | Worker count for the default machine pool (minimum 2) |
| `admin.create` | 40 | Create an htpasswd `cluster-admin` user |
| `admin.username` | 40 | Its username |
| `tags` | 40 | Extra tags (e.g. `ttl: daily`) |

## Secrets and credentials (environment only)

| Variable | Purpose |
|---|---|
| `AWS_PROFILE` | AWS credentials for Terraform and the AWS CLI |
| `RHCS_CLIENT_ID` / `RHCS_CLIENT_SECRET` | Red Hat service account for the RHCS Terraform provider |

## Adding an environment

1. Copy `config/sandbox/` to `config/<new-env>/` and change names, CIDRs and the operator role prefix.
2. `make foundation-up ENV=<new-env>` (10 is shared and will show no changes), then `make cluster-up ENV=<new-env>`.

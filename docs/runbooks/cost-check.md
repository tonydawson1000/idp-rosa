# Runbook: cost check

`make cost-check` is a **read-only** inventory of billable resources in the region:

- all ROSA clusters, including the pre-existing one
- running EC2, split into `project=idp-rosa` and everything else
- golden-path VMs (tagged `idp:managed-by=crossplane`), with `OVERDUE` once their `ttl` date has passed
- golden-path admin secrets, including any pending deletion (a pending one keeps its name reserved)
- detached network interfaces (free, but they block security group and VPC deletion)
  ([ADR-0026](../adr/0026-aws-virtual-machines-through-a-crossplane-golden-path.md)): delete their request in `idp-gitops`
- NAT gateways, Elastic IPs (with what each is attached to), load balancers (with their `project` and cluster
  name), unattached EBS volumes
- for each environment with `config/<env>/azure.yaml`: the Azure resource groups the platform manages (named
  `<group_prefix>-*` or tagged `idp:managed-by=crossplane`), the platform identity group from
  `110-crossplane-azure`, the golden-path VM group from `110-crossplane-azure` (when `config/<env>/azure-vm.yaml` exists),
  how many resources each holds and whether its `ttl` tag has passed; other groups in the
  subscription are only counted ([ADR-0025](../adr/0025-azure-resource-groups-through-crossplane-with-workload-identity.md))

Run it with the AWS profile set and `rosa` logged in. The script passes the region from `config/account.yaml`.
The Azure section also needs `az login` and `ARM_SUBSCRIPTION_ID` ([Crossplane Azure up](crossplane-azure-up.md));
without them it says it skipped, and the AWS sections still run. It never prints an Azure ID.

## What to expect

| Section | Cluster up | After `make cluster-down` |
|---|---|---|
| ROSA clusters | ours plus the pre-existing one | only the pre-existing one |
| EC2 tagged `project=idp-rosa` | the workers (`<cluster>-workers-*`) | none |
| Golden-path VMs | one row per requested VM, `ok` until its `ttl` | unchanged: VMs aren't part of the cluster and keep running (and billing) until their request is deleted |
| EC2 not tagged | the pre-existing cluster's workers | unchanged |
| NAT gateways | one `idp-rosa` per environment VPC | unchanged (persistent `020-network`) |
| Elastic IPs | our NAT EIP, plus the ingress load balancer's IP (`Used by: ELB net/...`) | the load balancer's IP is gone |
| Load balancers | our ingress NLB (`Project: idp-rosa`, `Cluster: <cluster>`) | none of ours |
| Unattached EBS volumes | none | none |
| Security groups left by deleted clusters | the live cluster's `<cluster-id>-vpce-private-router` group, `in use` | none: any `LEFTOVER` row is from an earlier cycle |
| Azure resource groups | the identity group (1 resource) and each requested group, `ok` while empty | unchanged: Crossplane's groups stay and are adopted on rebuild ([ADR-0019](../adr/0019-keep-crossplane-resources-across-rebuilds.md)) |

Azure statuses: `HAS RESOURCES` means something billable may be inside: list it with
`az resource list -g <group> -o table`. `TTL PASSED` means the request has expired: remove it from git so
Crossplane deletes the group. `NOT NAMED <prefix>-*` should never appear (the Azure policy denies it): investigate.

Anything of ours still listed after `cluster-down` is a possible orphan: see [orphan cleanup](orphan-cleanup.md).

## Where the money goes (sandbox)

| Item | Bills while cluster is down? | Lever |
|---|---|---|
| ROSA HCP cluster fee (hourly, via AWS Marketplace) | No | `make cluster-down` |
| Worker EC2 (`compute.replicas` × `compute.machine_type`) | No | Smaller type or fewer replicas (min 2) |
| Load balancers created by the cluster | No (removed with cluster) | Check for orphans |
| NAT gateway + EIP | **Yes** | `single_nat_gateway: true`; destroy `020-network` for long breaks |
| VPC flow logs (CloudWatch ingest + storage) | Mostly no: little traffic without a cluster | `flow_logs.traffic_type: REJECT`, short `retention_days`, or `enabled: false` |
| S3 state, Secrets Manager, IAM, OIDC | Negligible | none needed |
| Azure resource groups and the managed identity | No: empty groups and managed identities are free | Keep groups empty; whatever a group holds bills on the subscription |

Check current prices on the AWS ROSA and EC2 pricing pages. Rates aren't recorded here because they change.

## Budget

`010-account-roles` creates an **account-wide** monthly budget with email alerts (`config/account.yaml → budget`,
recipients from `TF_VAR_budget_alert_emails`; see [ADR-0017](../adr/0017-budget-alerting.md)). It measures cost
**before credits**: the account is currently credit-covered, so the invoice shows $0 while real usage is not.
It's account-wide rather than tag-filtered because Marketplace ROSA fees carry no resource tags. It
therefore also includes the pre-existing cluster's spend.

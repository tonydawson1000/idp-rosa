# Runbook: cost check

`make cost-check` is a **read-only** inventory of billable resources in the region:

- all ROSA clusters, including the pre-existing one
- running EC2, split into `project=idp-rosa` and everything else
- NAT gateways, Elastic IPs (with what each is attached to), load balancers (with their `project` and cluster
  name), unattached EBS volumes

Run it with the AWS profile set and `rosa` logged in. The script passes the region from `config/account.yaml`.

## What to expect

| Section | Cluster up | After `make cluster-down` |
|---|---|---|
| ROSA clusters | ours plus the pre-existing one | only the pre-existing one |
| EC2 tagged `project=idp-rosa` | the workers (`<cluster>-workers-*`) | none |
| EC2 not tagged | the pre-existing cluster's workers | unchanged |
| NAT gateways | one `idp-rosa` per environment VPC | unchanged (persistent `20-network`) |
| Elastic IPs | our NAT EIP, plus the ingress load balancer's IP (`Used by: ELB net/...`) | the load balancer's IP is gone |
| Load balancers | our ingress NLB (`Project: idp-rosa`, `Cluster: <cluster>`) | none of ours |
| Unattached EBS volumes | none | none |
| Security groups left by deleted clusters | the live cluster's `<cluster-id>-vpce-private-router` group, `in use` | none: any `LEFTOVER` row is from an earlier cycle |

Anything of ours still listed after `cluster-down` is a possible orphan: see [orphan cleanup](orphan-cleanup.md).

## Where the money goes (sandbox)

| Item | Bills while cluster is down? | Lever |
|---|---|---|
| ROSA HCP cluster fee (hourly, via AWS Marketplace) | No | `make cluster-down` |
| Worker EC2 (`compute.replicas` × `compute.machine_type`) | No | Smaller type or fewer replicas (min 2) |
| Load balancers created by the cluster | No (removed with cluster) | Check for orphans |
| NAT gateway + EIP | **Yes** | `single_nat_gateway: true`; destroy `20-network` for long breaks |
| VPC flow logs (CloudWatch ingest + storage) | Mostly no: little traffic without a cluster | `flow_logs.traffic_type: REJECT`, short `retention_days`, or `enabled: false` |
| S3 state, Secrets Manager, IAM, OIDC | Negligible | none needed |

Check current prices on the AWS ROSA and EC2 pricing pages. Rates aren't recorded here because they change.

## Budget

`10-account-roles` creates an **account-wide** monthly budget with email alerts (`config/account.yaml → budget`,
recipients from `TF_VAR_budget_alert_emails`; see [ADR-0017](../adr/0017-budget-alerting.md)). It measures cost
**before credits**: the account is currently credit-covered, so the invoice shows $0 while real usage is not.
It's account-wide rather than tag-filtered because Marketplace ROSA fees carry no resource tags. It
therefore also includes the pre-existing cluster's spend.

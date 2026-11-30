# Runbook: orphan cleanup

Orphans are billable resources that outlive the Terraform state that created them, for example after a
failed destroy or a lost state file.

## Detect

```bash
make cost-check
rosa list clusters
aws elbv2 describe-load-balancers --region eu-west-2 --query 'LoadBalancers[].[LoadBalancerName,VpcId]'
```

Suspect anything in the sandbox VPC when `make output STACK=40-cluster` shows no cluster.

## Resolve, in this order

1. **Cluster still in OCM but not in state:** `rosa delete cluster -c <name> --watch`, then
   `rosa delete operator-roles` and `rosa delete oidc-provider` **only if** they're not managed by `30-cluster-iam`.
   Normally they are, so leave them.
2. **Load balancers / security groups in the sandbox VPC:** delete them in the console or CLI after
   confirming they carry the cluster's `kubernetes.io/cluster/...` tag.
3. **Re-sync state:** `make plan STACK=<stack>` and import or remove until the plan is clean.

!!! danger
    Never delete anything tagged with, or named after, the pre-existing cluster or `ManagedOpenShift`.

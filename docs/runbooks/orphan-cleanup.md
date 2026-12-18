# Runbook: orphan cleanup

Orphans are billable resources that outlive the Terraform state that created them, for example after a
failed destroy or a lost state file.

## Detect

```bash
make cost-check
rosa list clusters
aws elbv2 describe-load-balancers --region eu-west-2 --query 'LoadBalancers[].[LoadBalancerName,VpcId]'
```

Suspect anything in the sandbox VPC when `make output STACK=500-cluster` shows no cluster.

## Resolve, in this order

1. **Cluster still in OCM but not in state:** `rosa delete cluster -c <name> --watch`, then
   `rosa delete operator-roles` and `rosa delete oidc-provider` **only if** they're not managed by `030-cluster-iam`.
   Normally they are, so leave them.
2. **Load balancers in the sandbox VPC:** delete them in the console or CLI after
   confirming they carry the cluster's `kubernetes.io/cluster/...` tag.
3. **Security groups left by deleted clusters:** ROSA HCP creates a `<cluster-id>-vpce-private-router` security
   group for each cluster's PrivateLink endpoint and doesn't always delete it with the cluster, so one can be left
   after every `make cluster-down`. Each is free, but they pile up, count against the per-region security group
   quota and stop the VPC being deleted. A group is `LEFTOVER` only when **all** of these are true: it carries our
   `project=idp-rosa` tag, its name is `<cluster-id>-vpce-private-router`, Red Hat no longer lists a cluster with
   that id, and no network interface uses it. `make cost-check` and `make orphan-cleanup` use the same checks.

    ```bash
    make orphan-cleanup                            # dry run: lists the groups and what it would delete
    CONFIRM_ORPHAN_CLEANUP=yes make orphan-cleanup # deletes them
    make orphan-cleanup                            # check: "Nothing to delete."
    ```

    It is all or nothing: it deletes only when **every** group whose cluster is gone is `LEFTOVER`. If any one fails
    a check (for example it still has a network interface), or `rosa` can't say which clusters exist, it deletes
    nothing and names the group to look at. The groups of a live cluster are left alone. Groups without our tag
    (the pre-existing cluster, `ManagedOpenShift`) are never considered.

    **What is lost:** nothing in use; each group only served a deleted cluster's endpoint. If AWS answers
    `DependencyViolation`, something still references the group: stop and investigate rather than forcing it.
4. **Re-sync state:** `make plan STACK=<stack>` and import or remove until the plan is clean.

!!! danger
    Never delete anything tagged with, or named after, the pre-existing cluster or `ManagedOpenShift`.

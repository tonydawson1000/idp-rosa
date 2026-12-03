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
2. **Load balancers in the sandbox VPC:** delete them in the console or CLI after
   confirming they carry the cluster's `kubernetes.io/cluster/...` tag.
3. **Security groups left by deleted clusters:** ROSA HCP creates a `<cluster-id>-vpce-private-router` security
   group for each cluster's PrivateLink endpoint and doesn't always delete it with the cluster, so one can be left
   after every `make cluster-down`. Each is free, but they pile up, count against the per-region security group
   quota and stop the VPC being deleted. `make cost-check` marks them `LEFTOVER` when all of these are true:
   it carries our `project=idp-rosa` tag, Red Hat no longer lists a cluster with that id, and no network interface
   uses it. Delete only those:

    ```bash
    SG=<sg-id from the LEFTOVER row>
    # Check again: our tag, the dead cluster's id, and 0 network interfaces
    aws ec2 describe-security-groups --region eu-west-2 --group-ids "$SG" \
      --query 'SecurityGroups[0].{name:GroupName,project:Tags[?Key==`project`]|[0].Value,cluster:Tags[?Key==`api.openshift.com/id`]|[0].Value}'
    rosa list clusters                       # that cluster id must not be listed
    aws ec2 describe-network-interfaces --region eu-west-2 --filters "Name=group-id,Values=$SG" \
      --query 'length(NetworkInterfaces)'    # must be 0
    aws ec2 delete-security-group --region eu-west-2 --group-id "$SG"
    ```

    **What is lost:** nothing in use; the group only served the deleted cluster's endpoint. If AWS answers
    `DependencyViolation`, something still references it: stop and investigate rather than forcing it.
    Run `make cost-check` again: the row should be gone.
4. **Re-sync state:** `make plan STACK=<stack>` and import or remove until the plan is clean.

!!! danger
    Never delete anything tagged with, or named after, the pre-existing cluster or `ManagedOpenShift`.

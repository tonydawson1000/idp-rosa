# Runbook: cluster down (end of day)

**Stack:** `500-cluster` only. Foundations (account roles, VPC, OIDC, operator roles) are kept.

## One command

`make sandbox-down` does this for the `sandbox` and ends with a summary of each step and `RESULT: SUCCESS` or
`FAILED`. It checks your AWS sign-in (starting the browser sign-in if it has expired), destroys `500-cluster` without
asking for approval, then runs `make cost-check`. What is lost: the cluster and everything only on it. Foundation
stacks, and what Crossplane created in the clouds, stay
([ADR-0019](../adr/0019-keep-crossplane-resources-across-rebuilds.md)).

## Steps

1. Load your environment and check both logins are current
   ([Logging in](../getting-started/workstation-setup.md#logging-in)): `set -a; . ~/.config/idp-rosa/env; set +a`.
2. Save anything on the cluster you want to keep. **Everything on it is lost.**
3. No need to run `make gitops-down` first: destroying the cluster deletes nothing inside it, so nothing cascades
   ([ADR-0020](../adr/0020-gitops-bootstrap.md)). Crossplane-managed AWS resources stay ([ADR-0019](../adr/0019-keep-crossplane-resources-across-rebuilds.md)).
4. Optional: `make cluster-logout` revokes your `make cluster-login` token and deletes its kubeconfig. Destroying the
   cluster invalidates the token anyway; this just tidies the file.
5. `make cluster-down`. Review the destroy plan: it must list only `500-cluster` resources. Type `yes`.
6. `make cost-check`. Expect no `idp-rosa` instances or load balancers. The NAT gateway and its EIP remain by design. A `LEFTOVER` security group is removed with [Orphan cleanup](orphan-cleanup.md) (step 3).
7. The ROSA list at the top of the same `make cost-check` output no longer shows `idp-sandbox`. The pre-existing cluster is still listed and must be untouched.

## If destroy hangs or fails

- Re-run `make cluster-down`. Destroys usually succeed on a retry.
- Load balancers or security groups created by the cluster can block VPC changes later. See [Orphan cleanup](orphan-cleanup.md).

# Runbook: cluster down (end of day)

**Stack:** `40-cluster` only. Foundations (account roles, VPC, OIDC, operator roles) are kept.

## Steps

1. Save anything on the cluster you want to keep. **Everything on it is lost.**
2. `make cluster-down`. Review the destroy plan: it must list only `40-cluster` resources. Type `yes`.
3. `make cost-check`. Expect no `idp-rosa` instances or load balancers. The NAT gateway and its EIP remain by design.
4. `rosa list clusters` no longer shows `idp-sandbox`. The pre-existing cluster is still listed and must be untouched.

## If destroy hangs or fails

- Re-run `make cluster-down`. Destroys usually succeed on a retry.
- Load balancers or security groups created by the cluster can block VPC changes later. See [Orphan cleanup](orphan-cleanup.md).

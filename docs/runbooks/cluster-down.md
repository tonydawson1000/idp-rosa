# Runbook: cluster down (end of day)

**Stack:** `40-cluster` only. Foundations (account roles, VPC, OIDC, operator roles) are kept.

## Steps

1. Load your environment and check both logins are current
   ([Logging in](../getting-started/workstation-setup.md#logging-in)): `set -a; . ~/.config/idp-rosa/env; set +a`.
2. Save anything on the cluster you want to keep. **Everything on it is lost.**
3. `make cluster-down`. Review the destroy plan: it must list only `40-cluster` resources. Type `yes`.
4. `make cost-check`. Expect no `idp-rosa` instances or load balancers. The NAT gateway and its EIP remain by design. A `LEFTOVER` security group is removed with [Orphan cleanup](orphan-cleanup.md) (step 3).
5. The ROSA list at the top of the same `make cost-check` output no longer shows `idp-sandbox`. The pre-existing cluster is still listed and must be untouched.

## If destroy hangs or fails

- Re-run `make cluster-down`. Destroys usually succeed on a retry.
- Load balancers or security groups created by the cluster can block VPC changes later. See [Orphan cleanup](orphan-cleanup.md).

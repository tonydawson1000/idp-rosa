# Runbook: foundation up

**When:** first deployment of an environment, or after changing `config/account.yaml`,
`config/<env>/network.yaml` or the `operator_roles` part of `cluster.yaml`.
**Stacks:** `10-account-roles` → `20-network` → `30-cluster-iam`. These persist and are **not** part of the daily cycle.

## Steps

1. `make preflight ENV=sandbox` passes.
2. `make foundation-plan ENV=sandbox`. Read every plan. Check that:
    - `10-account-roles` creates roles named `idp-HCP-ROSA-*` and touches nothing named `ManagedOpenShift*`
    - `20-network` creates exactly the subnets and NAT gateways in the config
3. `make foundation-up ENV=sandbox`. Each stack asks for `yes`.
4. Confirm: `make output STACK=30-cluster-iam` shows an `oidc_config_id`.

## Cost note

The NAT gateway and its Elastic IP bill hourly even when no cluster exists. To stop that cost over a long
break, destroy `20-network` (needs `CONFIRM_FOUNDATION_DESTROY=yes`, and the cluster must be down first).

## Tearing foundations down (rare)

Order matters, top-down: cluster first, then 30, 20, then 10 (only if no other environment uses it).

```bash
make cluster-down ENV=sandbox
CONFIRM_FOUNDATION_DESTROY=yes make destroy STACK=30-cluster-iam ENV=sandbox
CONFIRM_FOUNDATION_DESTROY=yes make destroy STACK=20-network ENV=sandbox
```

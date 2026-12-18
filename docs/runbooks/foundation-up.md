# Runbook: foundation up

**When:** first deployment of an environment, or after changing `config/account.yaml`,
`config/<env>/network.yaml` or the `operator_roles` part of `cluster.yaml`.
**Stacks:** `010-account-roles` → `020-network` → `030-cluster-iam`. These persist and are **not** part of the daily cycle.

## Steps

1. `make preflight ENV=sandbox` passes.
2. `make foundation-plan ENV=sandbox`. Read every plan. Check that:
    - `010-account-roles` creates roles named `idp-HCP-ROSA-*` and touches nothing named `ManagedOpenShift*`. Its
      account-wide guardrails (`config/account.yaml → guardrails`) affect every bucket in the account: before turning
      on S3 Block Public Access, check that no bucket needs public access ([ADR-0024](../adr/0024-account-guardrails-and-bucket-cost-visibility.md))
    - `030-cluster-iam` creates only what ROSA needs: the OIDC configuration and the operator roles. Crossplane's
      roles are in `100-crossplane-aws` ([Crossplane AWS up](crossplane-aws-up.md))
    - `020-network` creates exactly the subnets and NAT gateways in the config
3. `make foundation-up ENV=sandbox`. Each stack asks for `yes`.
4. Confirm: `make output STACK=030-cluster-iam` shows an `oidc_config_id`.

## Cost note

The NAT gateway and its Elastic IP bill hourly even when no cluster exists. To stop that cost over a long
break, destroy `020-network` (needs `CONFIRM_FOUNDATION_DESTROY=yes`, and the cluster must be down first).

## Tearing foundations down (rare)

Order matters, top-down: cluster first, then 30, 20, then 10 (only if no other environment uses it).

```bash
make cluster-down ENV=sandbox
CONFIRM_FOUNDATION_DESTROY=yes make destroy STACK=030-cluster-iam ENV=sandbox
CONFIRM_FOUNDATION_DESTROY=yes make destroy STACK=020-network ENV=sandbox
```

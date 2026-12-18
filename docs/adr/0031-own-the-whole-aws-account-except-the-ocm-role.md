# 0031 Own the whole AWS account, except the OCM role

- **Status:** Accepted
- **Date:** 2026-12-18
- **Deciders:** platform engineering

## Context and problem statement

[ADR-0007](0007-coexist-with-existing-rosa.md) had this repo coexist with a ROSA cluster that the `rosa` CLI built
(`rosa-demo1`), its VPC (`10.0.0.0/16`) and its `ManagedOpenShift-*` account and operator roles. That cluster and
its roles were deleted on 2026-12-18. What remains is the OCM role `ManagedOpenShift-OCM-Role-*`, which links the
AWS account to the Red Hat organisation and so to the ROSA entitlement. What does this repo now need to stay
away from?

## Decision drivers

- Keep the link to Red Hat: losing the OCM role breaks every cluster create until it is recreated and relinked.
- Keep the guardrails that cost nothing, so a cluster built later with the CLI's defaults can't collide with ours.
- Stop the agents, runbooks and budget planning around a cluster that no longer exists.

## Considered options

1. **Own the whole account except the OCM role, and keep the cheap guardrails**
2. Drop every guardrail ADR-0007 added
3. Leave ADR-0007 as it is

## Decision outcome

Chosen option: **1**.

- Never touch anything prefixed `ManagedOpenShift`, above all the OCM role. The Claude Code rules that deny
  `rosa delete ocm-role`, `rosa delete user-role` and `rosa delete account-roles` stay.
- Our account roles keep the `idp` prefix. The schema and precondition still refuse a prefix starting with
  `ManagedOpenShift`, the CLI's default.
- `10.0.0.0/16` stays out of the address plan ([ADR-0015](0015-network-address-plan.md)), now because it is the CLI's
  default machine CIDR.
- Everything else not tagged `project=idp-rosa` (Control Tower, single sign-on, the partner's roles, AWS
  service-linked roles, default VPCs) belongs to the AWS organisation or AWS: report it, never change it.
- The account budget no longer carries `rosa-demo1`'s spend. It is set to the sandbox estimate from
  [ADR-0016](0016-cluster-sizing-and-cost.md) plus headroom (`config/account.yaml`).

### Consequences

- Good: anything new in the account that isn't ours or the organisation's is worth asking about.
- Good: the budget alert fires within days of a cluster left running, instead of weeks.
- Bad: no cluster built by the CLI is left to compare against; the Black Belt agent compares with the CLI's
  documented defaults instead.

## Pros and cons of the options

### 2. Drop every guardrail

- Good: less code. Bad: the prefix and CIDR checks cost nothing and protect a cluster built later by hand.

### 3. Leave ADR-0007 as it is

- Bad: docs, agents and the budget keep describing a cluster that is gone.

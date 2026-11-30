# 0002 Use ROSA with Hosted Control Planes

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

ROSA comes in two architectures: **Classic** (control plane and infra nodes run in our account) and
**Hosted Control Planes (HCP)** (control plane runs in a Red Hat-owned account). Which do we build on?

## Decision drivers

- Red Hat's direction: HCP is recommended for new customers. Classic is in sunset, with new Classic
  clusters restricted (dates vary across Red Hat pages; check the
  [ROSA lifecycle page](https://access.redhat.com/node/7087075)).
- Cost: daily destroy/recreate and a small sandbox.
- Speed: faster provisioning helps the daily cycle.

## Considered options

1. ROSA HCP
2. ROSA Classic

## Decision outcome

Chosen option: **ROSA HCP**.

### Consequences

- Good: no control-plane or infra EC2 in our account; faster create/delete; minimum of 2 workers; supported direction.
- Good: STS-only, so no long-lived IAM keys in clusters.
- Bad: needs account roles, operator roles and an OIDC config created up front (handled by stacks 10 and 30).
- Bad: workers reach the control plane over PrivateLink, so a VPC we own is required (stack 20).

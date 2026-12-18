# 0007 Coexist with the pre-existing ROSA setup

- **Status:** Superseded by [0031](0031-own-the-whole-aws-account-except-the-ocm-role.md)
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

The AWS account already contains a ROSA cluster built with the `rosa` CLI (with Red Hat Black Belts),
plus its account roles (CLI default prefix `ManagedOpenShift`). How does the Terraform-managed setup relate to it?

## Considered options

1. **Coexist: our own account role prefix, never touch existing resources**
2. Reuse the existing account roles as data sources
3. Import the existing cluster into Terraform

## Decision outcome

Chosen option: **1**. Account role prefix `idp` (enforced in schema and precondition: must not start with
`ManagedOpenShift`); operator roles prefixed per cluster.

### Consequences

- Good: zero risk to the existing cluster; this repo owns everything it manages, end to end.
- Good: proves the from-scratch path we'd use in a new account.
- Bad: two sets of account roles exist in one account.
- Guardrails: Claude Code permission rules deny `rosa delete account-roles`; `make preflight` reports prefix collisions;
  runbooks forbid touching `ManagedOpenShift*` resources.

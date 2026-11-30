# 0010 Use terraform-aws-modules/vpc

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

ROSA HCP needs a VPC we own. Red Hat's `rosa-hcp` module ships a `vpc` submodule; the community
`terraform-aws-modules/vpc` module is the de-facto standard.

## Decision outcome

Chosen option: **`terraform-aws-modules/vpc`**, pinned, with ROSA subnet role tags set explicitly.

- Good: explicit cost controls (`single_nat_gateway`), widely used and documented, and reusable for non-ROSA projects.
- Bad: we must set the subnet tags ROSA/OpenShift expect ourselves (done in `stacks/20-network`).
- Revisit if Red Hat's submodule adds features we need (for example shared-VPC patterns).

# 0003 Provision with Terraform and the RHCS provider

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

The existing cluster was created imperatively with the `rosa` CLI. We need a declarative, repeatable,
reviewable way to create, change and destroy clusters, with configuration held as code.

## Decision drivers

- Team familiarity: Terraform
- Declarative desired state with drift detection
- Supports AWS and Red Hat (OCM) resources in one tool
- Works for the daily destroy/recreate and for future CI/CD

## Considered options

1. **Terraform + `terraform-redhat/rhcs` provider + `terraform-redhat/rosa-hcp/rhcs` modules**
2. Scripted `rosa` CLI
3. Cluster API (CAPA `ROSAControlPlane`)
4. OCM / AWS console (ClickOps)
5. CloudFormation / AWS Controllers for Kubernetes

## Decision outcome

Chosen option: **1**. Use the official modules' submodules (account roles, OIDC, operator roles, cluster),
pinned to exact versions, wired together by our own stacks.

### Consequences

- Good: one tool for AWS and OCM resources; plan/apply review; state tracks everything.
- Good: Red Hat maintains the provider and modules.
- Bad: provider behaviour lags the CLI for some newer features. Use the CLI for read-only checks and break-glass only.
- Bad: default machine pools created by the cluster module need care on upgrades (see Red Hat's
  [Terraform HCP upgrade guide](https://cloud.redhat.com/experts/rosa/terraform-hcp-upgrade/)).

## Pros and cons of the options

### 2. Scripted `rosa` CLI

- Good: reference tool; the Black Belts used it; good for learning and debugging.
- Bad: imperative, with no state or drift detection. Scripts grow into a fragile bespoke tool.

### 3. Cluster API (CAPA)

- Good: Kubernetes-native and GitOps-friendly; suits fleet management from a hub cluster.
- Bad: needs a management cluster first, which we don't have. **Revisit** once the IDP cluster exists
  and we manage several workload clusters.

### 4. Console

- Bad: not repeatable and not code. Rejected.

### 5. CloudFormation / ACK

- Bad: no first-party ROSA HCP support found. Rejected.

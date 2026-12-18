# 0004 Split infrastructure into lifecycle layers

- **Status:** Accepted; stack names changed by [0030](0030-number-stacks-in-bands-and-give-crossplane-one-stack-per-cloud.md)
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

The sandbox cluster is destroyed every evening and recreated every morning. VPC, IAM roles and OIDC
config don't need to churn, and destroying them daily adds time, risk (IAM eventual consistency, orphaned
load balancers blocking VPC deletion) and blast radius.

## Considered options

1. One root module per environment
2. **Stacks layered by lifecycle, each with its own state**
3. Terragrunt-managed stacks

## Decision outcome

Chosen option: **2**:

| Stack | Scope | Lifecycle |
|---|---|---|
| 00-bootstrap | account | once |
| 10-account-roles | account | once, shared by all clusters |
| 20-network | environment | persistent |
| 30-cluster-iam | cluster | persistent |
| 40-cluster | cluster | daily up/down |

State key: `<project>/<env|account>/<stack>/terraform.tfstate`. Upper stacks read lower ones through
`terraform_remote_state`. `scripts/tf.sh` is the only way stacks are run, so key layout and guards
(foundations need `CONFIRM_FOUNDATION_DESTROY=yes`; bootstrap can't be destroyed) live in one place.

### Consequences

- Good: `cluster-down` can't touch foundations; faster rebuilds; small plans that are easy to review.
- Good: maps directly onto future environments (IDP cluster, workload cluster).
- Bad: apply order matters and outputs couple the stacks. Documented in runbooks and the Makefile.
- Neutral: plain Makefile + script instead of Terragrunt keeps tooling minimal. Revisit if environments multiply.

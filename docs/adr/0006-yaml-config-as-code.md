# 0006 Configuration as YAML, read by Terraform

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

Configuration values (versions, sizes, CIDRs, prefixes, tags) must be stored as code, separate from the
logic, and stay readable by tools other than Terraform as the IDP grows (portal, GitOps, scripts).

## Considered options

1. **YAML files per environment, `yamldecode` in Terraform, JSON Schema validated**
2. `.tfvars` per environment
3. Terragrunt `inputs`

## Decision outcome

Chosen option: **1**:

- `config/account.yaml` for account-wide settings; `config/<env>/{network,cluster}.yaml` per environment
- schemas in `config/schema/`, enforced by pre-commit (`check-jsonschema`)
- semantic checks (required values set, AZs match region) enforced at plan time with `terraform_data` preconditions
- secrets never live in config; they come from environment variables or are generated into Secrets Manager

### Consequences

- Good: tool-agnostic; a future Backstage template or GitOps tool can read and write the same files.
- Good: IDE autocompletion through the `yaml-language-server` schema comments.
- Bad: no Terraform type-checking of YAML. Mitigated by the schemas plus preconditions.

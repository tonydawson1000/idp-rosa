# Terraform conventions (stacks/)

## Stack anatomy

Every stack has the same files:

| File | Contents |
|---|---|
| `versions.tf` | `required_version >= 1.10.0`, `backend "s3" {}` (partial; 00-bootstrap has none), providers with `~>` pins |
| `config.tf` | `variable "env"` (env-scoped stacks), `locals` that `yamldecode` config files, merged `local.tags`, provider blocks, `terraform_data "config_guard"` preconditions |
| `main.tf` | resources / module calls |
| `remote_state.tf` | `terraform_remote_state` reads of lower layers (only when needed) |
| `outputs.tf` | every output has a `description`; never output secrets |
| `.terraform.lock.hcl` | committed; locked for darwin_arm64, darwin_amd64, linux_amd64, linux_arm64 |

## Rules

- Read values from `local.account` / `local.network` / `local.cluster` (YAML). No literals for anything an
  environment might change.
- `default_tags` on the AWS provider = `local.tags` (account tags + env + stack). Don't tag resources individually
  unless a module needs `tags` passed explicitly (the rhcs modules do).
- Required-but-unset config → `terraform_data.config_guard` precondition with an error message naming the file and key.
- Upstream modules: `terraform-redhat/rosa-hcp/rhcs//modules/<sub>` and `terraform-aws-modules/*`, **exact** `version`.
  Before bumping, read the module's changelog and record breaking changes in the PR.
- Lower layers are read through `terraform_remote_state` with keys `<project>/<env|account>/<stack>/terraform.tfstate`
  (must match `scripts/tf.sh`).
- The RHCS provider block is empty: auth is `RHCS_CLIENT_ID` / `RHCS_CLIENT_SECRET` from the environment.
- Anything in `500-cluster` must tolerate destroy/recreate every day (no deletion protection, zero-day secret recovery windows).
- New stack? Use the `add-stack` skill: it updates `scripts/tf.sh` scope rules, the Makefile, mkdocs nav and docs.

## Security scanning

trivy runs in pre-commit. HIGH and CRITICAL block commits. Fix findings where possible. A suppression needs an inline
`#trivy:ignore:<ID>` with the reason **and** a row in `docs/architecture/security-exceptions.md`, in the same change.

## Checks before handing back

`make fmt validate`. If credentials are available, also `make plan STACK=<changed stack>`, and summarise the
adds/changes/destroys. Never apply.

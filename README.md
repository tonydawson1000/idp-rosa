# idp-rosa

Terraform-managed **Red Hat OpenShift Service on AWS with Hosted Control Planes (ROSA HCP)** for an internal
developer platform. All configuration lives as code in `config/`; all operations run through `make`.

```text
config/        YAML settings (account-wide + per environment), JSON-Schema validated
stacks/        Terraform, one state per layer, numbered in bands (ADR-0030):
  00-bootstrap          S3 state bucket                      once per account
  010-account-roles     account roles, budget, guardrails    once per account
  020-network           VPC + subnets + NAT                  persistent
  030-cluster-iam       OIDC config + operator roles         persistent
  100-crossplane-aws    Crossplane's AWS provider roles      persistent
  110-crossplane-azure  Crossplane's Azure identities        persistent
  500-cluster           ROSA HCP cluster                     destroyed/recreated daily
scripts/       tf.sh (runs every stack), preflight.sh, cost-check.sh
docs/          MkDocs/TechDocs site: getting started, runbooks, ADRs, reference
.claude/       Claude Code skills and persona agents
```

## Quick start

Works on macOS, Linux and Windows (via WSL2). Set up tools first: `docs/getting-started/workstation-setup.md`.

```bash
set -a; . ~/.config/idp-rosa/env; set +a   # AWS profile, Red Hat service account, budget emails (docs/getting-started/workstation-setup.md)

make preflight          # read-only checks, lists any REQUIRED config still unset
make bootstrap          # once per AWS account
make foundation-up      # account roles, VPC, OIDC + operator roles
make cluster-up         # start of day
make cluster-down       # end of day (foundations stay)
make cost-check         # confirm nothing billable was left behind
```

## Documentation

- Workstation setup (macOS, Linux, Windows/WSL2): `docs/getting-started/workstation-setup.md`
- New AWS account: `docs/getting-started/aws-account-prerequisites.md`
- First deployment: `docs/getting-started/first-deployment.md`
- Runbooks: `docs/runbooks/`
- Decisions: `docs/adr/`
- Browse locally: `make docs-serve`. A Backstage instance renders it via `catalog-info.yaml`.

## Development

```bash
# Install tools for your OS (macOS / Linux / Windows-WSL2): docs/getting-started/workstation-setup.md
pre-commit install
make fmt validate lint docs
```

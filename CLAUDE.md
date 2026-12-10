# idp-rosa

Terraform-managed **ROSA HCP** clusters on AWS (`eu-west-2`) for an internal developer platform (IDP).
First of several platform-engineering projects, so conventions here are meant to be reused.
Phase 1: one `sandbox` cluster destroyed and recreated daily. Later: an IDP cluster plus a workload cluster.

## Layout

- `config/` holds ALL settings as YAML (`account.yaml`, `<env>/{network,cluster}.yaml`), validated by `config/schema/*.json`
- `stacks/NN-name/` holds Terraform root modules, one state each, applied in number order:
  `00-bootstrap` (state bucket) → `10-account-roles` → `20-network` → `30-cluster-iam` → `40-cluster` (the only daily layer)
- `scripts/tf.sh` is the ONLY way stacks run (state key layout, guards). The Makefile wraps it.
- `docs/` is MkDocs/TechDocs: `adr/` (MADR), `runbooks/`, `getting-started/`, `reference/` (generated; never hand-edit)
- `.claude/` holds skills and persona agents
- Sibling repos (ADR-0012): `idp-gitops` (cluster config, services, golden-path APIs) and `idp-team-<name>-requests`.
  Every IDP repo name starts with `idp-`. Crossplane-managed resources survive cluster rebuilds; purge only on request (ADR-0019)

## Commands

```bash
make help                          # all targets
make preflight [ENV=sandbox]       # read-only checks; run before any apply
make plan STACK=20-network         # plan one stack
make foundation-plan|foundation-up # stacks 10-30
make cluster-plan|cluster-up|cluster-down   # stack 40 only
make sandbox-up|sandbox-down       # daily routine in one command: sign-ins, stack 40 auto-approved, gitops, summary
make cluster-login|cluster-logout          # private kubeconfig for oc; password never on argv
make gitops-up|gitops-status               # GitOps layer (ADR-0020), after cluster-up
make gitops-down [CONFIRM_GITOPS_DOWN=yes] # dry run unless confirmed; keeps what Argo CD deployed
make validate fmt lint docs        # no credentials needed
make cost-check status             # read-only
```

Shell: bash everywhere. macOS/Linux natively, Windows via WSL2 only (ADR-0013). Keep scripts POSIX-friendly bash 3.2+
(macOS default) and portable across BSD/GNU tools: no `sed -i`, no GNU-only flags.
Credentials and private values come from the environment only: `AWS_PROFILE`, `RHCS_CLIENT_ID`, `RHCS_CLIENT_SECRET`,
`TF_VAR_budget_alert_emails` (treat the git repo as readable by anyone: never commit emails or other personal data).

## Hard rules

- **Never run apply/destroy (or `make *-up|*-down|apply|destroy` including `gitops-up|gitops-down`, `rosa create|delete|edit`) unless the user
  explicitly asks in this conversation.** Show the plan summary first. Don't use `AUTO_APPROVE=1` interactively.
  Exception, the daily sandbox: when the user says "cluster up" run `make sandbox-up`; "tear down" or "destroy" the cluster, run `make sandbox-down` (both in the background, then report the summary). They auto-approve stack 40 only.
- **Never touch the pre-existing ROSA cluster or anything prefixed `ManagedOpenShift`** (ADR-0007).
  Our account roles use prefix `idp`.
- Never put secrets, account ids or credentials in git, config YAML, docs or command output summaries.
- Never destroy `00-bootstrap`. Foundation stacks (10/20/30) only with explicit user instruction.
- Values belong in `config/*.yaml`, not hard-coded in `.tf`. Changing config shape means updating the schema
  and `docs/configuration.md` in the same change.
- A significant decision (new tool/provider, layout, security posture, cost) needs an ADR: use the `new-adr` skill.
- Don't invent sizes, versions, budgets or emails. Values marked `# REQUIRED` are the user's to supply.
- Git (ADR-0018): never commit to `main`. Branch as `<type>/<short-desc>`. Commit only when asked.
  Host-neutral: say "the git host" or "the git repo", never a provider name, except in the adapter files ADR-0018 lists.
  Messages and PR titles are Conventional Commits with a **required scope** from: `bootstrap account-roles network
  cluster-iam cluster config scripts docs adr claude repo ci deps changelog`. Lowercase imperative subject, `!` for breaking
  (destroys/replaces a persistent resource, incompatible config schema, changed state keys). Commits are SSH-signed.
  Never use `--no-verify`, `--no-gpg-sign` or force-push. Before opening/updating a PR: `make changelog TITLE="<pr title>"`
  and commit `CHANGELOG.md`. Use the `conventional-pr` skill.

## Conventions

- Terraform: see `stacks/CLAUDE.md`. Docs: see `docs/CLAUDE.md`.
- Pin everything: Terraform (`.terraform-version`), providers (`~>` + committed `.terraform.lock.hcl`), modules (exact).
- After changing Terraform: `make fmt validate`, then `make plan STACK=...` if credentials are available.

## Personas (`.claude/agents/`)

`platform-architect`, `terraform-engineer`, `sre-operator`, `security-reviewer`, `finops-analyst`, `devex-advocate`,
`rosa-aws-black-belt-ninja` (read-only ROSA HCP specialist: prerequisites, STS/OIDC, networking, upgrades, failed installs).
Use the reviewers (security, finops) on any change to IAM, networking or sizing before it is applied.

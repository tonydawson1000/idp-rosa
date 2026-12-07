# First deployment

Prerequisites: [Workstation setup](workstation-setup.md) and [AWS account prerequisites](aws-account-prerequisites.md) are done, and `make preflight` passes.
All commands are bash. On Windows, run them in the WSL Ubuntu terminal.

Load your environment file and log in first ([Logging in](workstation-setup.md#logging-in)):

```bash
set -a; . ~/.config/idp-rosa/env; set +a   # AWS_PROFILE, RHCS_*, TF_VAR_budget_alert_emails: kept out of git
```

| Step | Command | Notes |
|---|---|---|
| 1. Fill in REQUIRED config | edit `config/account.yaml`, `config/sandbox/*.yaml` | `make preflight` lists what's missing |
| 2. State bucket | `make bootstrap` | Once per account ([runbook](../runbooks/bootstrap-new-account.md)) |
| 3. Foundations | `make foundation-plan` then `make foundation-up` | Account roles, VPC, OIDC + operator roles ([runbook](../runbooks/foundation-up.md)) |
| 4. Cluster | `make cluster-plan` then `make cluster-up` | Takes roughly 15–30 min ([runbook](../runbooks/cluster-up.md)) |
| 5. Log in | `make cluster-login`, then the `export KUBECONFIG=...` it prints | See [Cluster up](../runbooks/cluster-up.md#log-in) |
| 6. End of day | `make cluster-down` then `make cost-check` | ([runbook](../runbooks/cluster-down.md)) |

Every `apply` and `destroy` shows the plan and waits for you to type `yes`.

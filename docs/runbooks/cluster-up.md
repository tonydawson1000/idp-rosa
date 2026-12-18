# Runbook: cluster up (start of day)

**Stack:** `500-cluster`. **Duration:** roughly 15–30 minutes (record actual times below).

## One command

`make sandbox-up` does this whole runbook for the `sandbox` and ends with a summary of each step and
`RESULT: SUCCESS` or `FAILED`. It checks your AWS (and Azure) sign-in and starts the browser sign-in if it has
expired, runs `make preflight`, applies `500-cluster` without asking for approval, then runs `make gitops-up`,
`make cluster-login` (a fresh kubeconfig for the new cluster) and `make gitops-status`. Only the cluster layer is auto-approved. Use the steps below for other environments, or to run
one step on its own after a failure. Without a browser (WSL/SSH), run `aws sso login --use-device-code` first.

Run from a bash shell: macOS/Linux terminal, or WSL Ubuntu on Windows ([Workstation setup](../getting-started/workstation-setup.md)).
All the checks are read-only.

## Before you start

1. Load your environment and log in to AWS ([Logging in](../getting-started/workstation-setup.md#logging-in)):

    ```bash
    set -a; . ~/.config/idp-rosa/env; set +a
    aws sso login              # WSL/SSH: aws sso login --use-device-code
    ```

    There's no Red Hat login: the `make` targets below run `rosa` as the Red Hat service account.

2. Check nothing is left over from the last cycle: `make cost-check`. Expect no cluster for this environment in the
   ROSA list, no `idp-rosa` instances or load balancers, and only the environment's NAT gateway and its Elastic IP
   (persistent, by design). Anything not tagged `idp-rosa` isn't ours: report it, don't touch it
   ([ADR-0031](../adr/0031-own-the-whole-aws-account-except-the-ocm-role.md)). Anything else tagged `idp-rosa`: see
   [Orphan cleanup](orphan-cleanup.md) before going on.
3. `make preflight` must end `Preflight PASSED`. A warning that `idp` account roles already exist is expected once
   `010-account-roles` is applied. Preflight also checks that the pinned `openshift_version` is still offered (Red Hat
   retires older patch releases). If it isn't, preflight lists the newest versions: update `openshift_version` in a
   pull request before going on.
4. Check the foundation hasn't drifted. Both must report `No changes`:

    ```bash
    make plan STACK=020-network
    make plan STACK=030-cluster-iam
    ```

## Steps

1. `make cluster-plan`. For `sandbox` expect `6 to add, 0 to change, 0 to destroy`: the cluster, its default
   ingress, the admin password and its Secrets Manager secret and version, and a config guard.
2. `make cluster-up`. Review the plan and type `yes`. Terraform waits until the control plane **and** worker nodes
   are ready.
3. `make status`
4. Next, install GitOps: [GitOps up](gitops-up.md).

## Log in

```bash
make cluster-login                      # ENV=sandbox by default
export KUBECONFIG="$HOME/.config/idp-rosa/kube/idp-sandbox.kubeconfig"   # the line it prints
oc get nodes
```

`make cluster-login` logs in as the htpasswd `cluster-admin` ([ADR-0008](../adr/0008-htpasswd-now-oidc-later.md)). It reads
the password from AWS Secrets Manager and exchanges it for a token without the password appearing on any command line
or on disk. It writes the token to a private kubeconfig (mode `0600`) for this cluster only and never changes
`~/.kube/config`. Running it again replaces (and revokes) the earlier token. The token lasts until it expires (24 hours
by default), until `make cluster-logout`, or until the cluster is destroyed.

The htpasswd identity provider can take a few minutes after the cluster turns `ready` before logins work:
`make cluster-login` retries for up to four minutes. Needs `jq` and `oc` ([Workstation setup](../getting-started/workstation-setup.md)).

## If it fails

| Symptom | Likely cause | Action |
|---|---|---|
| `config/...: ... is REQUIRED` | Unset config value | Set it and re-run |
| Quota errors | `eu-west-2` vCPU quota | `rosa verify quota --region eu-west-2` |
| Version not available | Version retired | `make preflight` lists the newest offered versions; update `openshift_version` |
| Apply interrupted | Partial cluster | Re-run `make cluster-up`; if stuck, `make cluster-down` then up |
| Remote state not found | Foundations not applied for this env | [Foundation up](foundation-up.md) |

## Timings log

| Date | Duration | Notes |
|---|---|---|
| 2026-12-01 | 16 min | `sandbox`, 4.22.20, 2 × m6a.xlarge; first full cycle (cluster-down took 14 min) |
| 2026-12-07 | 18 min | `sandbox`, 4.22.20, 2 × m6a.xlarge |
| 2026-12-03 | 18 min | `sandbox`, 4.22.20, 2 × m6a.xlarge; 2 nodes ready, 22/22 operators healthy |
| 2026-12-18 | 16 min | `sandbox`, 4.22.20, 2 × m6a.xlarge; `make sandbox-up` 23 min in total with GitOps |

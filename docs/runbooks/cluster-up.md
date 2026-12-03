# Runbook: cluster up (start of day)

**Stack:** `40-cluster`. **Duration:** roughly 15–30 minutes (record actual times below).

Run from a bash shell: macOS/Linux terminal, or WSL Ubuntu on Windows ([Workstation setup](../getting-started/workstation-setup.md)).
All the checks are read-only.

## Before you start

1. Load your environment and log in ([Logging in](../getting-started/workstation-setup.md#logging-in)):

    ```bash
    set -a; . ~/.config/idp-rosa/env; set +a
    aws sso login              # WSL/SSH: aws sso login --use-device-code
    rosa login --use-auth-code # WSL/SSH: rosa login --use-device-code
    ```

2. Check nothing is left over from the last cycle: `make cost-check`. Expect no cluster for this environment in the
   ROSA list, no `idp-rosa` instances or load balancers, and only the environment's NAT gateway and its Elastic IP
   (persistent, by design). The pre-existing cluster's instances, NAT gateways, Elastic IPs and load balancer are
   listed too: leave them alone ([ADR-0007](../adr/0007-coexist-with-existing-rosa.md)). Anything else tagged
   `idp-rosa`: see [Orphan cleanup](orphan-cleanup.md) before going on.
3. `make preflight` must end `Preflight PASSED`. A warning that `idp` account roles already exist is expected once
   `10-account-roles` is applied.
4. Check the pinned OpenShift version is still offered (Red Hat retires older patch releases):

    ```bash
    grep openshift_version config/sandbox/cluster.yaml
    rosa list versions --hosted-cp | grep '^4\.'
    ```

    If it's no longer listed, update `openshift_version` in a pull request before going on.

5. Check the foundation hasn't drifted. Both must report `No changes`:

    ```bash
    make plan STACK=20-network
    make plan STACK=30-cluster-iam
    ```

## Steps

1. `make cluster-plan`. For `sandbox` expect `6 to add, 0 to change, 0 to destroy`: the cluster, its default
   ingress, the admin password and its Secrets Manager secret and version, and a config guard.
2. `make cluster-up`. Review the plan and type `yes`. Terraform waits until the control plane **and** worker nodes
   are ready.
3. `make status`

## Log in

```bash
SECRET=$(make -s output STACK=40-cluster | awk -F'"' '/admin_secret_name/{print $2}')
CREDS=$(aws secretsmanager get-secret-value --secret-id "$SECRET" --query SecretString --output text)
oc login "$(echo "$CREDS" | jq -r .api_url)" \
  -u "$(echo "$CREDS" | jq -r .username)" -p "$(echo "$CREDS" | jq -r .password)"
oc get nodes
```

Needs `jq` (installed in [Workstation setup](../getting-started/workstation-setup.md)). The htpasswd identity provider can take a few minutes after the cluster turns `ready` before logins work.

## If it fails

| Symptom | Likely cause | Action |
|---|---|---|
| `config/...: ... is REQUIRED` | Unset config value | Set it and re-run |
| Quota errors | `eu-west-2` vCPU quota | `rosa verify quota --region eu-west-2` |
| Version not available | Version retired | `rosa list versions --hosted-cp`, update `openshift_version` |
| Apply interrupted | Partial cluster | Re-run `make cluster-up`; if stuck, `make cluster-down` then up |
| Remote state not found | Foundations not applied for this env | [Foundation up](foundation-up.md) |

## Timings log

| Date | Duration | Notes |
|---|---|---|
| 2026-12-01 | 16 min | `sandbox`, 4.22.20, 2 × m6a.xlarge; first full cycle (cluster-down took 14 min) |
| 2026-12-03 | 18 min | `sandbox`, 4.22.20, 2 × m6a.xlarge; 2 nodes ready, 22/22 operators healthy |

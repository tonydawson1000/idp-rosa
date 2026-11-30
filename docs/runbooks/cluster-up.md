# Runbook: cluster up (start of day)

**Stack:** `40-cluster`. **Duration:** roughly 15–30 minutes (record actual times below).

## Steps

Run from a bash shell: macOS/Linux terminal, or WSL Ubuntu on Windows ([Workstation setup](../getting-started/workstation-setup.md)).

1. `export AWS_PROFILE=... RHCS_CLIENT_ID=... RHCS_CLIENT_SECRET=...`
2. `make preflight`
3. `make cluster-up`. Review the plan and type `yes`. Terraform waits until the control plane **and** worker nodes are ready.
4. `make status`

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
| | | |

---
name: rosa-preflight
description: Read-only readiness check before any ROSA/Terraform apply - tools, AWS and Red Hat logins, eu-west-2 quota, account-role prefix collisions, and REQUIRED config values. Use before cluster-up, foundation-up, or when the user asks "are we ready", "why is plan failing", or about account prerequisites.
---

# ROSA preflight

Read-only. Never fix anything in AWS/OCM from this skill. Report and recommend.

1. Run `make preflight ENV=<env>` (default `sandbox`) and capture the output.
2. For each `[FAIL]`/`[WARN]`, explain the cause and the exact fix:
   - No AWS credentials → user runs `export AWS_PROFILE=<profile>` and logs in. Suggest `! aws sso login` (add `--use-device-code` in WSL) if they use SSO. Never ask for keys.
   - `RHCS_*` unset → user exports the Red Hat service account. See `docs/getting-started/aws-account-prerequisites.md` §6.
   - rosa not logged in → preflight logs in as the Red Hat service account in its own config (`~/.config/idp-rosa/ocm.json`), so check `RHCS_CLIENT_ID` / `RHCS_CLIENT_SECRET` are loaded from the env file and still valid (Red Hat console → service accounts). If the secret was rotated, the user deletes that file. Don't suggest a personal `rosa login` for this: it doesn't affect the scripts.
   - OpenShift version not offered → list the newest versions preflight printed; **ask the user** which one to pin (update `openshift_version` via a PR).
   - Native Windows shell detected → user must work in WSL2 (`docs/getting-started/workstation-setup.md`).
   - Missing tools → point to the user's OS section of `docs/getting-started/workstation-setup.md`.
   - Quota → `rosa verify quota --region <region>` for detail; quotas are per region (prereqs §4).
   - Prefix collision → `rosa list account-roles` and compare with `config/account.yaml → account_roles.prefix`. If the roles were created by this repo (state exists), it's fine.
   - REQUIRED config → list the keys. **Ask the user for values; never invent sizes, versions, budgets or emails.** Helpful read-only lookups: `rosa list versions --hosted-cp`, `rosa list instance-types --hosted-cp`.
3. Also check, read-only: `make cost-check` (its first section is `rosa list clusters`), to see whether our cluster already exists and whether any other cluster has appeared in the account.
4. Finish with a short verdict: **ready** / **not ready** + the ordered list of things the user must do.

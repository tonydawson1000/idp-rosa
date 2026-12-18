---
name: cluster-up
description: Start-of-day creation of the ROSA HCP cluster (stack 500-cluster) with preflight, plan review, explicit approval, apply and login verification. Only when the user explicitly asks to bring the cluster up.
disable-model-invocation: true
---

# Cluster up

Follows `docs/runbooks/cluster-up.md`. ENV defaults to `sandbox`; use the env the user names.

1. **Preflight:** run the `rosa-preflight` checks (`make preflight ENV=<env>`). Stop on any FAIL and report.
2. **Plan:** `make cluster-plan ENV=<env>`. Summarise for the user: resources to add/change/destroy, cluster name,
   OpenShift version, machine type × replicas. Flag anything unexpected, especially any destroy outside `500-cluster`
   or anything touching `ManagedOpenShift*`.
3. **Approval:** ask the user to confirm. Proceed only on an explicit yes in this conversation.
4. **Apply:** `make cluster-up ENV=<env>`. Terraform prompts for `yes`, so tell the user to approve it in the
   permission prompt. This takes roughly 15–30 minutes. Run it in the background and wait for completion; don't poll aggressively.
5. **Verify:** `make status ENV=<env>`; `rosa describe cluster -c <cluster_name>` shows `ready`. Give the user the
   login snippet from the runbook. Don't fetch or print the admin password yourself unless they ask.
6. **Record:** offer to add the duration to the runbook's timings log.

On failure: use the runbook's "If it fails" table. Never retry destructively without asking.

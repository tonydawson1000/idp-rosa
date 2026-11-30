---
name: cluster-down
description: End-of-day destroy of ONLY the ROSA HCP cluster layer (40-cluster), keeping foundations, followed by a cost check. Only when the user explicitly asks to take the cluster down.
disable-model-invocation: true
---

# Cluster down

Follows `docs/runbooks/cluster-down.md`.

1. Remind the user that **everything on the cluster is lost** and ask whether anything needs saving.
2. Confirm the target: `make output STACK=40-cluster ENV=<env>` and `rosa list clusters`. Make sure the cluster
   to destroy is ours (`cluster_name` from `config/<env>/cluster.yaml`), **never** the pre-existing one.
3. Get explicit approval in this conversation, then run `make cluster-down ENV=<env>` (Terraform prompts `yes`).
   Never destroy stacks 00-30 from this skill.
4. Verify: `make cost-check`. Report that there are no `idp-rosa` instances or load balancers, and that the NAT gateway
   remains (expected). Report any orphans and point to `docs/runbooks/orphan-cleanup.md`. Don't delete orphans without approval.

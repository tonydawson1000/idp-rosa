# 0019 Keep Crossplane-managed resources across cluster rebuilds; purge only on request

- **Status:** Accepted
- **Date:** 2026-12-07
- **Deciders:** platform engineering

## Context and problem statement

Crossplane, running on a ROSA cluster, creates AWS resources (first S3 buckets) from requests committed to git
([ADR-0012](0012-repository-strategy.md)). Those resources live outside the cluster. The `sandbox` cluster is
destroyed and recreated daily (`make cluster-down` / `make cluster-up`, [ADR-0016](0016-cluster-sizing-and-cost.md)),
and other clusters may later be rebuilt the same way.

Destroying a cluster doesn't ask Crossplane to delete anything: the cluster simply stops existing, and the AWS
resources stay. So every teardown has to answer one question. Should the resources the cluster created be kept, so
the next cluster can manage them again, or deleted?

An earlier plan deleted them before every cluster destroy. That makes a routine daily rebuild destructive to data,
and it makes deleting data a side effect rather than a decision.

## Decision drivers

- Deleting data must be a conscious choice, never a side effect of a routine rebuild
- Destroy and redeploy must be repeatable: a rebuilt cluster ends up managing the same resources as before
- It must still be possible to remove everything a cluster created, all of it or a chosen subset, including as part
  of a teardown
- Nothing billable may be left untracked: kept resources must be visible
- Production data needs protection beyond a teardown flag

## Considered options

1. **Keep by default and re-adopt by name; purge as an explicit, optional step**
2. Always delete Crossplane-managed resources as part of `cluster-down`
3. Keep, with no purge tooling (manual cleanup in the AWS console or CLI)

## Decision outcome

Chosen option: **1**.

**Default: keep.** `make cluster-down` never deletes Crossplane-managed resources. The next `make cluster-up` and
GitOps bootstrap re-apply the same requests from git, and Crossplane adopts the existing resources rather than
creating new ones. That requires:

- **Fixed, predictable names.** Each Composition sets the resource's external name from the request, for example
  `mlz-idp-<team>-<name>-<env>` for a bucket. Generated names can't be adopted.
- **AWS access that survives the rebuild.** Crossplane's IAM role, and the cluster OIDC configuration it trusts,
  live in a persistent layer (`30-cluster-iam`), not in the daily `40-cluster` layer.
- **No cascading delete during teardown.** Teardown must never delete Argo CD's root application or the request
  objects: Argo CD would prune them and Crossplane would delete the AWS resources.

**Optional purge, chosen deliberately each time.** Three entry points, all guarded by an explicit confirmation
variable (like the foundation destroy guard) and showing a dry-run listing first:

| Entry point | When | What it does |
|---|---|---|
| `make resources-purge [SELECTOR=<labels>]` | Cluster is up | 1. Pauses Argo CD automatic sync, which would otherwise recreate what is deleted. 2. Deletes all managed resources, or those matching a label selector (for example `team=x` or `env=sandbox`). 3. Waits until Crossplane has deleted them in AWS. |
| `make cluster-down PURGE=all\|<labels>` | Teardown | Runs the purge above, then the normal cluster destroy |
| `make resources-sweep` | Cluster already gone or broken | Finds IDP-managed resources in AWS by tag and lists them; deletes only with explicit confirmation. A safety net, not the normal path. |

**Protection that a purge respects.** Crossplane's management policies decide whether it may delete a resource. A
resource whose policies leave out `Delete` (for example a bucket tagged for production) is released by a purge and
stays in AWS.

**Visibility.** Every Crossplane-managed resource carries tags identifying the IDP and its environment.
`make cost-check` lists them, so kept resources are never forgotten.

### Consequences

- Good: a daily rebuild never loses data, and the rebuilt cluster manages the same resources as before.
- Good: deletion is always a deliberate, logged command with a dry run, at whatever scope is chosen.
- Good: the sweep cleans up even when the cluster that created the resources no longer exists.
- Bad: kept resources keep costing money (small for empty buckets) and must be watched through `cost-check` and
  the account budget ([ADR-0017](0017-budget-alerting.md)).
- Bad: fixed names are global for S3. A name taken in another AWS account blocks the request; the Composition's
  naming must make collisions unlikely.
- Bad: three more scripts and their guards to build and test.

## Pros and cons of the options

### Option 1: keep by default, optional purge

- Good: safe by default, and repeatable; deletion is explicit and scoped.
- Bad: more tooling; kept resources need watching.

### Option 2: always delete at `cluster-down`

- Good: nothing left behind; simplest cost picture.
- Bad: every routine rebuild destroys data, which makes rebuilds risky and discourages them.
- Bad: teardown takes longer and depends on the cluster being healthy enough to delete things.

### Option 3: keep, no purge tooling

- Good: least to build.
- Bad: cleanup is manual, error-prone and easy to forget; resources pile up.

## More information

To check during implementation, against the current Crossplane v2 and AWS provider docs:

- How management policies and external-name adoption behave for namespaced managed resources in Crossplane v2.
- What deleting a bucket that still holds objects does (S3 refuses by default), and whether a purge empties it
  first or the provider has a force-destroy setting.
- How Argo CD's automatic sync is paused and resumed safely around a purge.

Revisit if a cluster becomes long-lived and production data moves onto the platform: production resources may need
a separate account and a stricter process than a make target.

# 0028 Adopt AWS golden-path VMs after a rebuild by looking up their IDs by tag at gitops-up

- **Status:** Proposed
- **Date:** 2026-12-14
- **Deciders:** platform engineering

## Context and problem statement

[ADR-0019](0019-keep-crossplane-resources-across-rebuilds.md) keeps Crossplane-managed resources across cluster
rebuilds. The rebuilt cluster re-applies the same requests from git, and Crossplane adopts what exists, which
"requires fixed, predictable names". That works for buckets and resource groups, whose external name *is* their
name.

It doesn't work for the AWS VM golden path ([ADR-0026](0026-aws-virtual-machines-through-a-crossplane-golden-path.md)).
The security group, its egress rule, the admin secret and the instance have fixed names and tags, but Crossplane
addresses them by an ID that AWS assigns at creation (`sg-…`, `sgr-…`, the secret's ARN, `i-…`). A new cluster has no
record of those IDs. On the 2026-12-14 rebuild the request `idp-requests/demo-01` didn't adopt last week's VM: its new
security group and secret failed on name clashes, and the old instance kept running with nothing managing it.
Deleting the request through git would then have left the old VM behind.

The Azure VM path had a related bug: its names hashed the request's uid, which also changes on every rebuild. There
the name is the ID, so fixed names are enough (idp-gitops PR #23). This ADR is about AWS only.

How does a rebuilt cluster learn the IDs of the AWS resources a request made before?

## Decision drivers

- ADR-0019 holds for VMs too: a rebuild must never make a second VM or orphan the first
- No account-specific ID in git (the repos are public, [ADR-0026](0026-aws-virtual-machines-through-a-crossplane-golden-path.md))
- No new component or credential on the cluster if we can avoid it
- Fail safe: when adoption can't be decided, nothing is created twice
- A request stays as simple as it is today: the requester never handles IDs

## Considered options

1. **gitops-up looks the IDs up by tag and hands them to the composition** through the VM EnvironmentConfig it
   already writes
2. A composition function that calls AWS while rendering (for example a Python function with an AWS SDK)
3. Write the IDs back into git after creation (a bot commit, or the requester copies them in)
4. Export the managed resources' external names at `cluster-down` and re-apply them at `cluster-up`
5. Don't keep VMs: delete them at `cluster-down` (an exception to ADR-0019 for VMs)

## Decision outcome

Chosen option: **1**, because it reuses what `make gitops-up` already does for the VM path (read-only lookups by tag
in phase 5, an EnvironmentConfig the template reads, IDs never printed or committed), adds no component or credential
to the cluster, and fails safe.

**Lookup (gitops-up phase 5).** As the person running `gitops-up`, read-only, in the configured region:

| Resource | Found by | Kept only if |
|---|---|---|
| Instance | tags `idp:managed-by=crossplane`, `idp:env=<env>`, `idp:request` | state is `pending`, `running`, `stopping` or `stopped` |
| Security group | the same tags, in the sandbox VPC | — |
| Egress rule | rules of that security group carrying the same tags | — |
| Admin secret | the same tags, name under the secret prefix | not pending deletion |

The result is an `adopt` map in the `idp-aws-vm` EnvironmentConfig, keyed by `idp:request` (`<namespace>.<name>`):
`{instanceId, securityGroupId, egressRuleId, secretArn}`. If a request has more than one of any kind, gitops-up
leaves that request out and warns. That request's creates then fail on the name clashes, as they did on 2026-12-14.
That's visible, and nothing is duplicated.

**Composition (idp-gitops).** For each composed resource, the template sets `crossplane.io/external-name` to the
first of these that exists:

1. the external name the observed composed resource already has (Crossplane set it at creation or adoption)
2. the ID from the `adopt` map for this request
3. nothing, so Crossplane creates the resource as today

Rule 1 means a stale map entry can only affect a resource that has no external name yet.

### Consequences

- Good: a rebuild adopts the existing VM, security group, egress rule and secret. No duplicate, no orphan, and
  deleting the request through git deletes what it made, as ADR-0019 intends.
- Good: no new component, credential or IAM right on the cluster. The lookups use the operator's own read rights, as
  phase 5 does today. Adopted resources carry the platform's tags, so the provider roles' tag conditions (ADR-0026)
  already cover them.
- Good: IDs stay out of git and out of command output. They live only in a cluster object.
- Bad: the map is a snapshot taken when gitops-up runs. A request deleted and re-added with the same name on the same
  cluster day may briefly point at the terminated instance. The lookup's state filter and rule 1 limit this. The
  live test below checks it, and the runbook says to rerun `make gitops-up` if it happens.
- Bad: phase 5 gets four more lookups, and the VM template gets more logic, which must be tested by rendering.
- Bad: adoption depends on tags. A resource whose tags were edited by hand isn't found and gets created again (the
  name clash then stops it, as above).

## Pros and cons of the options

### Option 1: tag lookup at gitops-up

- Good: reuses an existing, reviewed pattern (phase 5 lookups, EnvironmentConfig, IDs never printed)
- Good: no cluster-side AWS reads beyond what the providers already do
- Bad: a snapshot, refreshed only when gitops-up runs (acceptable: rebuilds always run it)

### Option 2: a function that calls AWS at render time

- Good: always current, with no snapshot
- Bad: a new component with its own AWS identity, IAM role and trust, a new supply-chain item to pin and review
- Bad: runs on every reconcile, so AWS API calls on every render

### Option 3: IDs written back to git

- Good: explicit and auditable
- Bad: account-specific IDs in public repos, against ADR-0026
- Bad: a bot with write access, or a manual step for requesters, contradicting the simple-request driver

### Option 4: export and re-import external names

- Good: exact, with no tag dependence
- Bad: needs a private store that outlives the cluster, and a step that must run before every teardown. A cluster
  lost without a clean `cluster-down` loses the record
- Bad: two more moving parts (export, import), each able to drift from what is in AWS

### Option 5: delete VMs at teardown

- Good: simplest; sandbox VMs are short-lived (a one-day `ttl`)
- Bad: an exception to ADR-0019 that makes a routine rebuild destroy a team's VM and its data
- Bad: doesn't scale to the workload clusters, where VMs outlive a day

## More information

- Verification before this ADR is accepted: request a VM, note its IDs, then run `make sandbox-down` and
  `make sandbox-up`. Expected: the composed resources' external names match the old IDs; CloudTrail shows no
  `RunInstances`, `CreateSecurityGroup` or `CreateSecret` for the request after the rebuild; `make cost-check` shows
  one VM. Then delete and re-add the request on the same cluster to test the stale-map case.
- Reviews: security reviewer (lookup scope, IDs in a cluster object) and platform architect, before the build.
- Follow-up: `make cost-check` could list golden-path resources whose `idp:request` has no request on the cluster
  (orphans), on AWS and Azure.
- Related: [ADR-0019](0019-keep-crossplane-resources-across-rebuilds.md),
  [ADR-0026](0026-aws-virtual-machines-through-a-crossplane-golden-path.md),
  [ADR-0027](0027-azure-virtual-machines-through-a-crossplane-golden-path.md).

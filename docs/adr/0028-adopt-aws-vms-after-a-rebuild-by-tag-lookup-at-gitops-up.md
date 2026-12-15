# 0028 Adopt AWS golden-path VMs after a rebuild by looking up their IDs by tag at gitops-up

- **Status:** Accepted (2026-12-15)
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
record of those IDs, and Crossplane has no import by tag: importing needs the provider's ID as the external name
([Crossplane: import existing resources](https://docs.crossplane.io/latest/guides/import-existing-resources/)). On
the 2026-12-14 rebuild the request `idp-requests/demo-01` didn't adopt last week's VM. Its new security group and
secret failed on name clashes, and the old instance kept running with nothing managing it.

The Azure VM path had a related bug: its names hashed the request's uid, which changes on every rebuild. On Azure
the name is the ID, so fixed names are enough (idp-gitops PR #23). This ADR is about AWS, and about any later golden
path whose resources get provider-assigned IDs.

How does a rebuilt cluster learn the IDs of the AWS resources a request made before?

## Decision drivers

- ADR-0019 holds for VMs too: a rebuild must never make a second VM or orphan the first
- No account-specific ID in git (the repos are public, ADR-0026)
- No new component or credential on the cluster if we can avoid it
- Fail closed: when adoption can't be decided safely, nothing is created
- Never adopt something the platform didn't make
- A request stays as simple as it is today: the requester never handles IDs

## Considered options

1. **gitops-up looks the IDs up and hands them to the composition** through the VM EnvironmentConfig it already
   writes
2. A component that looks the IDs up from the cluster: a composition function that calls AWS while rendering, or a
   provider-opentofu Workspace with Terraform data sources
3. Write the IDs back into git after creation (a bot commit, or the requester copies them in)
4. Export the managed resources' external names at `cluster-down` and re-apply them at `cluster-up`
5. Don't keep VMs: delete them at `cluster-down` (an exception to ADR-0019 for VMs)

In-cluster Crossplane features don't solve this. An Observe-only managed resource needs the same ID, and
`function-extra-resources` reads only Kubernetes objects, which a rebuild has lost.

## Decision outcome

Chosen option: **1**. It reuses what `make gitops-up` already does for the VM path: read-only lookups in phase 5, an
EnvironmentConfig the template reads, and IDs never printed or committed. It adds no component or credential to the
cluster, and it can fail closed.

### A new owner tag

The composition adds `idp:cluster=<cluster name>` to every resource it makes. Lookups filter on it, so an IDP cluster
and a workload cluster that share an environment never adopt each other's VMs.

### Lookup (gitops-up phase 5)

These lookups run read-only, as the operator running `gitops-up`, in the configured region. Each kind is matched
strictly, not by tags alone:

| Resource | Must match |
|---|---|
| Instance | tags `idp:managed-by=crossplane`, `idp:env`, `idp:cluster`, `idp:request`, and `Name=idp-vm-<ns>-<name>`. It must be in the sandbox VPC, in one of its private subnets, with the VM instance profile, a member of the adopted security group, and in state `pending`, `running`, `stopping` or `stopped` |
| Security group | the same tags, its fixed name `idp-vm-<ns>-<name>`, in the sandbox VPC |
| Egress rule | a rule of that security group carrying the same tags |
| Admin secret | its exact name `<prefix>/<ns>/<name>/admin`, not tags (a name is unique while it isn't pending deletion), and not pending deletion |

**All or nothing per request.** The map gets a request's IDs only when all four are found, are unique and link up:
the rule is in the security group, the instance is in it, and the secret's name is exact. Otherwise:

- **Nothing found:** the request is left out of the map, and Crossplane creates the VM as today.
- **Anything partial or duplicated:** the request is marked `blocked`, the template fails it with a clear message,
  and gitops-up warns with the request's name. Nothing is created for it until someone sorts it out.

**Fail closed.** The map is written in the same apply as the rest of the EnvironmentConfig, so a request can never
render with settings but without the map. A failed lookup stops gitops-up (`die`): it never writes an empty map. The
template fails if the `adopt` key is missing; an empty map is fine. Every ID is checked against its format
(`^i-`, `^sg-`, `^sgr-`, a Secrets Manager ARN under the prefix) before the apply. AWS CLI errors are shown with IDs
masked, as phase 4 does, and the output shows counts only.

### Composition (idp-gitops)

For each composed resource, the template sets `crossplane.io/external-name` to the first of these that exists:

1. the external name the observed composed resource already has, or nothing while a create is pending
   (`crossplane.io/external-create-pending`)
2. the ID from the `adopt` map for this request
3. nothing, so Crossplane creates the resource as today

Rule 1 is required, not just tidy. Crossplane applies composed resources server-side and forces its own fields. If
the template sent a map value after the provider had recorded an ID, it would overwrite that ID. If it stopped
sending a value it had set, the annotation would be removed. A render test checks that rule 1 wins over a different
map value.

A `blocked` request fails only while this cluster manages none of its resources. Otherwise a `gitops-up` run during a
create, when only some of the resources exist yet, would stop a healthy request.

The map also carries the instance's subnet. The template keeps the subnet an instance already has, then the adopted
one, and only picks the first private subnet for a new VM. The subnet list's order isn't fixed, and a different
subnet would replace the instance.

**The trust boundary is write access to the `idp-aws-vm` EnvironmentConfig.** Only cluster admins and `gitops-up` can
write it. Argo CD's controller can't, and must stay unable to.

### IAM (stack 36-aws-vm, built with this change)

`ManageOwnInstances` gets an `ec2:InstanceProfile` condition. Then even a mis-adopted instance can't be modified,
stopped or terminated unless it has the platform's profile (its tags can still be changed, apart from the ownership
tags). `ec2:Vpc` was also considered, but the service authorization reference doesn't offer it on the instance
resource, so the VPC can't be checked there.

### Consequences

- Good: a rebuild adopts the existing VM, security group, egress rule and secret. No duplicate, no orphan, and
  deleting the request through git deletes what it made, as ADR-0019 intends.
- Good: no new component or credential on the cluster. The lookups use the operator's read rights
  (`ec2:DescribeInstances`, `DescribeSecurityGroups`, `DescribeSecurityGroupRules`, `secretsmanager:ListSecrets`,
  never `GetSecretValue`).
- Good: IDs stay out of git and command output. They live only in a cluster object, which Argo CD can't write.
- Good: it's a reusable pattern for any golden path with provider-assigned IDs (for example RDS subnet groups, ENIs or
  EIPs): tag, look up at gitops-up, put an `adopt` map in an EnvironmentConfig, and have the template prefer observed
  over map over create.
- Bad: **adoption applies today's template to last week's VM.** A changed size or tags are applied, which may stop
  and start the instance. A changed first-boot script is stored but never re-run (ADR-0026).
- Bad: **the map is a snapshot from when gitops-up ran.** A stale entry heals itself. AWS never reuses instance or
  security group IDs, and a recreated secret gets a new ARN, so a stale entry can't point at someone else's resource.
  The provider reads a terminated instance or a deleted secret as absent, then creates the resource and records the
  new ID.
- Bad: **residual spoofing risk.** A principal in the account who can tag resources could build a look-alike that
  matches every filter. The strict filters, the exact secret name and the IAM condition make that hard, not
  impossible. A tag policy or SCP that lets only the provider roles set `idp:*` tags would close it. That needs AWS
  Organizations, which the ROSA trial account may not offer.
- Bad: someone can block a request's adoption by adding a duplicate. That's denial of service only: the request
  shows `blocked`.
- Bad: phase 5 gets more lookups, and the VM template gets more logic, which needs render tests.

## Pros and cons of the options

### Option 1: lookup at gitops-up

- Good: reuses an existing, reviewed pattern (phase 5 lookups, EnvironmentConfig, IDs never printed)
- Good: no new cluster-side AWS identity
- Bad: a snapshot, refreshed only when gitops-up runs (acceptable: every rebuild runs it)
- Bad: depends on an operator running gitops-up

### Option 2: a cluster-side lookup component

- Good: always current, with no operator step, so it suits rebuilds nobody watches (disaster recovery, self-service)
- Bad: a new component (a function, or provider-opentofu) with its own AWS identity, role and trust, and a new
  supply-chain item to pin and review
- Bad: a function variant calls AWS on every reconcile

### Option 3: IDs written back to git

- Good: explicit and auditable
- Bad: account-specific IDs in public repos, against ADR-0026
- Bad: a bot with write access, or a manual step for requesters

### Option 4: export and re-import external names

- Good: exact, with no dependence on tags
- Bad: needs a private store that outlives the cluster, and a step before every teardown. A cluster lost without a
  clean `cluster-down` loses the record
- Bad: two more moving parts, each able to drift from what is in AWS

### Option 5: delete VMs at teardown

- Good: simplest; sandbox VMs are short-lived (a one-day `ttl`)
- Bad: an exception to ADR-0019 that makes a routine rebuild destroy a team's VM and its data
- Bad: doesn't scale to the workload clusters, where VMs outlive a day

## More information

- **Refines ADR-0019:** "fixed, predictable names" is enough only for resources whose name is their ID. Resources
  with provider-assigned IDs use this ADR's lookup.
- **Verification before acceptance.** Request a VM, note its IDs, then run `make sandbox-down` and `make sandbox-up`.
  Expected:
  - the external names match the old IDs, and no managed resource has external name = its `metadata.name` (checks
    the upjet behaviour for these kinds)
  - CloudTrail shows no `RunInstances`, `CreateSecurityGroup` or `CreateSecret` for the request
  - `make cost-check` shows one VM

  Then test the failure paths:
  - delete and re-add the request on the same cluster
  - hand-edit an instance's tags, which must give `blocked` and no second instance
  - make a lookup fail, which must stop gitops-up
  - a second cluster with the same environment must adopt nothing
- **Revisit when** clusters are rebuilt without an operator running gitops-up. Option 2 then fits better.
- **Follow-ups:**
  - `make cost-check` lists golden-path resources whose `idp:request` has no request on any cluster (orphans), on AWS
    and Azure
  - Narrow the VM role's `PutSecretValue` from every secret under the prefix to the VM's own secret (found in review;
    it predates this ADR: one VM can overwrite another's secret)
- Related: [ADR-0019](0019-keep-crossplane-resources-across-rebuilds.md),
  [ADR-0026](0026-aws-virtual-machines-through-a-crossplane-golden-path.md),
  [ADR-0027](0027-azure-virtual-machines-through-a-crossplane-golden-path.md).

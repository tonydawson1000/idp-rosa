# 0030 Number stacks in bands, and give Crossplane one stack per cloud

- **Status:** Accepted
- **Date:** 2026-12-18
- **Deciders:** platform engineering

## Context and problem statement

[ADR-0004](0004-layered-stacks-and-state-split.md) split the infrastructure into stacks numbered by apply order:
00, 10, 20, 30, 40. The Crossplane work then fitted three stacks into the gap between 30 and 40: `35-azure-identity`,
`36-aws-vm` and `37-azure-vm`. Two problems followed.

- **The numbers stopped saying what a stack is for.** 35–37 are what the IDP adds for each cloud it deploys into,
  not ROSA foundations, and `30-cluster-iam` also held Crossplane's S3 role. The IDP will grow: more target
  environments (data centres, another cloud) and platform services (secrets, observability, security). There was no
  room or rule for where those go.
- **One stack's lock blocked another stack's destroy.** Stack 35 created the identity resource group and a
  `CanNotDelete` lock on it. Stack 37 put its VM identity into that same group, through a `data` lookup. Azure applies a
  lock to everything in its scope, so on 2026-12-18 destroying stack 37 failed with `ScopeLocked` until the lock was
  removed by hand.

Every stack was destroyed that day, so every state was empty: renaming stacks and moving resources between them cost
nothing, which it won't once anything is applied.

## Decision drivers

- A stack's number tells you its band (what kind of thing it is) as well as its order
- Room to add target environments and platform services without renaming anything again
- Clean security boundaries: what the cluster needs (cluster security) apart from what the IDP uses to create
  resources (IDP-created resource security), each with a limited blast radius
- A full teardown and rebuild ("destroy and redeploy") needs no manual step
- The rule that caused the lock failure is checked by a tool, not remembered

## Considered options

1. **Bands of three-digit numbers; one Crossplane stack per cloud; the lock depends on what it protects**
2. Renumber the existing stacks in a tight sequence (01, 02 … 08)
3. Keep the numbers; document removing the lock before a destroy
4. Keep 35 and 37 apart, giving the VM identity its own resource group and lock

## Decision outcome

Chosen option: **1**.

**Bands.** Every stack is `NNN-name`. The first digit is the band:

| Band | Holds | Today |
|---|---|---|
| `00` | The state bucket: once per account, local state, never destroyed | `00-bootstrap` |
| `010`–`099` | Account and cluster foundations: what a plain ROSA cluster needs | `010-account-roles`, `020-network`, `030-cluster-iam` |
| `100`–`199` | Target environments: one stack per place the IDP deploys into, holding the IDP's identity and guardrails there | `100-crossplane-aws`, `110-crossplane-azure` |
| `200`–`499` | Reserved for platform services' cloud prerequisites (for example secrets, observability, security) | none |
| `500`–`599` | Clusters: the daily layer | `500-cluster` |

New target environments take the next free ten in their band (for example `120` for a London data centre, `130` for
Manchester, `140` for another cloud). `00-bootstrap` keeps its name: renaming it would move its local state file, and
it sorts first anyway. Three digits keep the folder listing in apply order.

**One Crossplane stack per cloud.**

- `100-crossplane-aws` holds every IAM role Crossplane's AWS providers assume: the S3 provider role (moved from
  `030-cluster-iam`) and the EC2, Secrets Manager and VM instance roles (from `36-aws-vm`).
- `110-crossplane-azure` holds both Azure managed identities, their resource groups, roles and policies (from
  `35-azure-identity` and `37-azure-vm`).
- `030-cluster-iam` now holds only what ROSA needs: the OIDC configuration and the operator roles. That is the
  boundary between cluster security (010–099) and IDP-created resource security (100–199). Both bands trust the
  same OIDC issuer, but no stack in one band changes anything in the other.

**The lock depends on what it protects.** In `110-crossplane-azure` the lock on the identity group has a `depends_on`
listing every identity and federated credential in the group. Terraform creates the lock last and removes it first,
so applies and destroys need no manual step. The protection is unchanged: neither identity can delete itself.

**Checked by `make validate`.** `scripts/check-stack-boundaries.sh` fails when:

- a stack's name isn't `NNN-name`, or its `stack` tag doesn't match its folder
- a stack reads the state of a stack that doesn't exist, or isn't a lower layer
- a stack looks up a resource group with `data "azurerm_resource_group"`: a stack must own every group it puts
  resources in
- an Azure management lock has no `depends_on`

**What moved.** State keys follow the folder names, so every stack starts from a new, empty state. The old keys in the
state bucket hold empty states from the 2026-12-18 teardown; they are deleted once this is merged. The `stack` tag
on every resource changes to the new name: `make gitops-up` finds the VPC by `stack=020-network`. Accepted ADRs keep
the old names as a record; this table maps them:

| Old | New |
|---|---|
| `10-account-roles` | `010-account-roles` |
| `20-network` | `020-network` |
| `30-cluster-iam` | `030-cluster-iam` (without the S3 provider role) |
| `35-azure-identity`, `37-azure-vm` | `110-crossplane-azure` |
| `36-aws-vm`, and the S3 provider role from `30-cluster-iam` | `100-crossplane-aws` |
| `40-cluster` | `500-cluster` |

### Consequences

- Good: a stack's number says what it is, and there is room for new target environments and platform services.
- Good: cluster security and IDP-created resource security are in separate stacks and bands; an IDP identity change
  can't touch what the cluster needs.
- Good: a full teardown runs without a manual step, and the rule behind the 2026-12-18 failure is checked on every
  `make validate`.
- Good: one runbook per cloud for Crossplane (`crossplane-aws-up`, `crossplane-azure-up`) instead of three.
- Bad: every command, doc and habit that named `40-cluster` and the other stacks changes. Done in one change, while
  every state was empty.
- Bad: one Azure stack holds two golden paths' identities, so applying it for a VM change also plans the resource group
  identity. Both are small and reviewed together.
- Bad: the first rebuild from an empty account is the first time the new layout is applied: it has been validated,
  not yet applied.

## Pros and cons of the options

### Option 1: bands, one stack per cloud, lock `depends_on`

- Good: fixes the lock failure by design, and leaves room to grow.
- Good: the cluster's daily layer stands apart at 500.
- Bad: three-digit names are longer to type.

### Option 2: a tight sequence

- Good: short, tidy names.
- Bad: no room: the next stack between two others means another rename, with state moves once anything is applied.
- Bad: doesn't fix the lock failure.

### Option 3: keep the numbers, document the lock

- Good: no change to names, docs or habits.
- Bad: every destroy needs a manual step that someone has to remember; the failure has already happened once.

### Option 4: separate resource group and lock for the VM identity

- Good: each stack owns its own lock; no cross-stack lock at all.
- Bad: two identity groups and two locks to name, tag and police, for two identities that are used the same way.
- Bad: still two Azure stacks for one cloud.

## More information

- Amends [ADR-0004](0004-layered-stacks-and-state-split.md) (the stack names; the lifecycle layers stand),
  [ADR-0025](0025-azure-resource-groups-through-crossplane-with-workload-identity.md) (stack 35),
  [ADR-0026](0026-aws-virtual-machines-through-a-crossplane-golden-path.md) (stack 36) and
  [ADR-0027](0027-azure-virtual-machines-through-a-crossplane-golden-path.md) (stack 37).
- Proven by the first rebuild from an empty account (January 2027) and the full teardown after it.
- Revisit when a second cluster (an IDP cluster and a workload cluster) needs its own stack: it takes the next free
  number in the 500 band.

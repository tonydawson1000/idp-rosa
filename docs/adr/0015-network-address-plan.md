# 0015 Allocate cluster networks from a hierarchical, non-overlapping address plan

- **Status:** Proposed
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

Phase 3 adds two long-lived ROSA HCP clusters next to the daily-cycled `sandbox`: a **platform** cluster
that hosts the IDP itself (portal, GitOps, CI) and a **workloads** cluster that the IDP deploys to.
More workload environments, regions and AWS accounts may follow. Today `config/sandbox/network.yaml` uses
`10.0.0.0/16`, the same range as the pre-existing `rosa-vpc` / `rosa-demo1` cluster we must not touch
([ADR-0007](0007-coexist-with-existing-rosa.md)), and stack `40-cluster` leaves pod and service CIDRs at
the ROSA defaults. Machine (VPC) CIDRs cannot be changed after a cluster is created, so the address plan
has to be decided before the first long-lived cluster exists.

Which IPv4 ranges does each cluster get (VPC/machine, subnets, pods, services) so that clusters can later be
connected privately (peering, Transit Gateway, VPN) without renumbering?

## Decision drivers

- **No overlap where routing may be needed.** Private GitOps from the platform cluster to a private workload
  cluster API, shared services, and later on-premises connectivity all need unique VPC CIDRs.
- **Growth without renumbering.** New environments, regions and accounts get a slot from a reserved block;
  existing allocations never move.
- **Immutability.** The machine CIDR is fixed at install; a VPC's primary CIDR is fixed at creation.
  Getting it wrong means replacing the cluster and the VPC.
- **Coexistence.** Avoid `10.0.0.0/16` (`rosa-vpc`), `172.31.0.0/16` (default VPC) and every range ROSA or
  OVN-Kubernetes reserves.
- **Quota reality.** The account allows 5 VPCs (2 used) and 10 Elastic IPs (3 used) in `eu-west-2`.
- **Boring and cheap.** Plain YAML in git ([ADR-0006](0006-yaml-config-as-code.md)), no new paid service
  unless it earns its keep.
- **Unknown corporate ranges.** The organisation's on-premises and other AWS ranges are not yet known, so
  the plan must be easy to move as a whole before the first long-lived cluster is built.

## Considered options

1. Reuse the ROSA defaults (`10.0.0.0/16` VPC, default pod/service) in every isolated VPC
2. A unique `/16` VPC per cluster (`10.N.0.0/16`)
3. **A hierarchical plan: reserved supernet → region → tier → `/20` per cluster, recorded in git**
4. AWS VPC IP Address Manager (IPAM) pools allocating VPC CIDRs

Sub-decision for cluster-internal ranges:

- A. Keep the ROSA default pod (`10.128.0.0/14`) and service (`172.30.0.0/16`) CIDRs on every cluster
- B. **Unique pod and service CIDRs per cluster, from reserved non-routed blocks**
- C. Keep defaults now, rely on Submariner Globalnet if multi-cluster pod networking is ever needed

## Decision outcome

Chosen option: **3 with B**, because it is the smallest design that keeps every connectivity option open
(peering, Transit Gateway, VPN, Submariner) while costing nothing to run. The hierarchy maps one-to-one onto
IPAM pools, so option 4 stays a later migration rather than a redesign.

### Reserved blocks (never assign these to anything else)

| Block | Purpose |
|---|---|
| `10.64.0.0/12` | ROSA VPC (machine) CIDRs, all regions. Routed. |
| `10.128.0.0/10` | ROSA pod CIDRs. Cluster-internal, never assigned to a VPC. `10.128.0.0/14` inside it is left unallocated because it is the ROSA default (used by `rosa-demo1`). |
| `172.24.0.0/14` | ROSA service CIDRs. Cluster-internal, never assigned to a VPC. |

Ranges deliberately avoided: `10.0.0.0/16` (`rosa-vpc`), `172.31.0.0/16` (default VPC), `172.30.0.0/16`
(default service CIDR), `172.20.0.1` (reserved by ROSA HCP), `172.17.0.0/16` (used by some AWS services),
`100.64.0.0/16`, `100.88.0.0/16` and `169.254.0.0/17` (OVN-Kubernetes join, transit and masquerade).

### VPC hierarchy

```text
10.64.0.0/12   ROSA supernet (16 x /16)
├─ 10.64.0.0/14   eu-west-2 (this account and region)
│  ├─ 10.64.0.0/16   platform tier    (IDP platform clusters; 10.64.240.0/20 held for network services)
│  ├─ 10.65.0.0/16   non-prod tier    (dev/test workload clusters)
│  ├─ 10.66.0.0/16   prod tier        (production workload clusters)
│  └─ 10.67.0.0/16   sandbox/lab tier (ephemeral clusters, never routed to prod)
├─ 10.68.0.0/14   reserved: region 2
├─ 10.72.0.0/14   reserved: region 3
└─ 10.76.0.0/14   reserved: region 4
```

Each tier `/16` holds 16 cluster slots of `/20`. Allocation is per cluster, not per account, so moving a
cluster to a separate account later (for example a prod account under Control Tower) does not change its range.

### Initial allocations

| Env (`config/<env>/`) | Role | Cluster index | VPC = machine CIDR | Pod CIDR | Service CIDR | Host prefix |
|---|---|---|---|---|---|---|
| `sandbox` | daily-cycled sandbox | 1 | `10.67.0.0/20` | `10.132.0.0/15` | `172.24.32.0/19` | `/23` |
| `platform` | IDP platform cluster | 2 | `10.64.0.0/20` | `10.134.0.0/15` | `172.24.64.0/19` | `/23` |
| `workloads` | first workload cluster (non-prod, confirmed) | 3 | `10.65.0.0/20` | `10.136.0.0/15` | `172.24.96.0/19` | `/23` |
| reserved | 2nd platform cluster (rebuild, staging) | - | `10.64.16.0/20` | next free | next free | `/23` |
| reserved | network services (TGW attachments, egress, shared endpoints) | - | `10.64.240.0/20` | n/a | n/a | n/a |
| reserved | further non-prod workloads (dev, test, ...) | 4+ | `10.65.16.0/20` onwards | next free | next free | `/23` |
| reserved | prod workloads | 4+ | `10.66.0.0/20` onwards | next free | next free | `/23` |
| reserved | extra sandboxes | 4+ | `10.67.16.0/20` onwards | next free | next free | `/23` |

Pod and service slots come from a global cluster index `c` (1 to 30), counting slots from zero: pod CIDR is
`/15` slot `c+1` of `10.128.0.0/10` (slots 0 and 1 form the ROSA default `10.128.0.0/14`), service CIDR is
`/19` slot `c` of `172.24.0.0/14` (slot 0 unused).
The env names `platform` and `workloads` are confirmed (2026-11-30).

### Subnet layout inside every `/20`

Same offsets in every cluster, with room for three AZs even where only one is used today.

| Offset in the `/20` | Size | Use | Example (`platform`, `10.64.0.0/20`) | Usable IPs |
|---|---|---|---|---|
| `+0.0` | `/22` | private, AZ a | `10.64.0.0/22` | 1019 |
| `+4.0` | `/22` | private, AZ b | `10.64.4.0/22` | 1019 |
| `+8.0` | `/22` | private, AZ c | `10.64.8.0/22` | 1019 |
| `+12.0` | `/24` | public, AZ a | `10.64.12.0/24` | 251 |
| `+13.0` | `/24` | public, AZ b | `10.64.13.0/24` | 251 |
| `+14.0` | `/24` | public, AZ c | `10.64.14.0/24` | 251 |
| `+15.0` | `/24` | reserved (e.g. `/28` Transit Gateway attachment subnets per AZ) | `10.64.15.0/24` | - |

AWS reserves 5 addresses per subnet, hence 1019 and 251. The `sandbox` uses one AZ: private `10.67.0.0/22`
and public `10.67.12.0/24`; the AZ b and c slots stay free for a multi-AZ sandbox. A future private-only
cluster simply leaves the public slots unused.

Why `/20`: worker nodes, load balancers and VPC endpoints take VPC addresses; pods and services do not (they
use the pod and service CIDRs). About 3,000 private addresses per cluster is far above the node counts we expect,
and a `/20` per cluster fits 16 clusters per tier. A cluster that ever outgrows it is rebuilt in a new slot,
because the machine CIDR cannot be extended after install.

### Pod and service CIDRs (sub-decision B)

Red Hat *recommends, but does not require*, the same pod and service blocks on every ROSA cluster. We
deliberately choose unique ones because:

- Flat multi-cluster pod networking (Submariner via Advanced Cluster Management) needs non-overlapping pod
  and service CIDRs. Red Hat's ROSA Submariner guide says so explicitly. Globalnet can work around overlap,
  but adds NAT and has known limits (for example storage replication for disaster recovery).
- Pod and service CIDRs are set at install. Changing them later means rebuilding the long-lived platform and
  workloads clusters. Choosing unique ranges now is a config value; changing them later is a migration.
- Unique ranges make flow logs, network policies and incident triage unambiguous across clusters.

Pod size `/15` with host prefix `/23` gives 256 nodes and 510 pod IPs per node per cluster (the default `/14`
gives 512 nodes). Service `/19` gives 8,192 service IPs (the default `/16` gives 65,536). Both are capacity
assumptions to confirm, not verified requirements.

The GitOps path from platform to workloads does **not** depend on pod CIDRs: Argo CD talks to the workload
cluster's API endpoint, and pod egress leaving a cluster is expected to be source-NATed to the node address
(standard OVN-Kubernetes behaviour, assumed here and not verified against ROSA docs). It depends on the
**VPC CIDRs** being unique once the API is private.

### Verified facts and assumptions

| Statement | Status | Source |
|---|---|---|
| Machine CIDR must contain all VPC subnet CIDRs, which must be contiguous; minimum `/25` single-AZ, `/24` multi-AZ | Verified | [Machine CIDR module, openshift-docs](https://github.com/openshift/openshift-docs/blob/main/modules/machine-cidr-description.adoc) |
| ROSA HCP reserves `172.20.0.1` for the internal Kubernetes API; machine, pod and service CIDRs must not conflict with it | Verified | same as above |
| Machine CIDR cannot be changed after cluster creation | Verified | [CIDR range definitions (source)](https://github.com/openshift/openshift-docs/blob/main/networking/networking_overview/cidr-range-definitions.adoc), [rendered page](https://docs.redhat.com/en/documentation/red_hat_openshift_service_on_aws/4/html/networking_overview/cidr-range-definitions) |
| Defaults: service `172.30.0.0/16`, pod `10.128.0.0/14`, host prefix `/23`; same pod/service blocks across clusters recommended but not mandatory; must not overlap external services the cluster accesses | Verified | [Service CIDR](https://github.com/openshift/openshift-docs/blob/main/modules/service-cidr-description.adoc), [Pod CIDR](https://github.com/openshift/openshift-docs/blob/main/modules/pod-cidr-description.adoc), [Host prefix](https://github.com/openshift/openshift-docs/blob/main/modules/host-prefix-description.adoc) |
| OVN-Kubernetes reserves `100.64.0.0/16` (join), `100.88.0.0/16` (transit), `169.254.0.0/17` (masquerade, 4.17+); don't reuse them | Verified | [CIDR range definitions (source)](https://github.com/openshift/openshift-docs/blob/main/networking/networking_overview/cidr-range-definitions.adoc) |
| The self-managed HCP "management cluster overlap" ranges do not apply to ROSA (the section is excluded from ROSA docs) | Verified | same as above (`ifndef` for ROSA HCP) |
| Machine CIDR should be unique across environments; one VPC per ROSA cluster | Verified (Red Hat Cloud Experts guidance, not product docs) | [VPC and subnet IP address considerations with ROSA](https://cloud.redhat.com/experts/rosa/ip-addressing-and-subnets/) |
| Submariner on ROSA needs non-overlapping machine, pod and service CIDRs (or Globalnet) | Verified (Cloud Experts guidance) | [ACM Submariner on ROSA](https://cloud.redhat.com/experts/redhat/acm/submariner/rosa/) |
| VPC CIDR is `/16` to `/28`; primary CIDR can't be resized or removed; `172.17.0.0/16` best avoided | Verified | [AWS VPC CIDR blocks](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html) |
| VPC peering is impossible between overlapping CIDRs | Verified | [How VPC peering works](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html) |
| IPAM Free Tier excludes private IPv4 management; Advanced Tier is billed per active IP per hour | Verified | [Amazon VPC pricing (IPAM tab)](https://aws.amazon.com/vpc/pricing/), [Modify IPAM tier](https://docs.aws.amazon.com/vpc/latest/ipam/mod-ipam-tier.html) |
| Pod and service CIDRs cannot be changed after install on ROSA HCP | Assumed (treated as immutable; not found stated for ROSA HCP) | - |
| Pod egress to other VPCs is SNATed to the node IP | Assumed | - |
| Corporate / on-premises / other AWS ranges don't use `10.64.0.0/12`, `10.128.0.0/10`, `172.24.0.0/14` | **Unknown, must be confirmed** | - |

Red Hat's docs site blocks automated fetching, so the product-doc rows were checked against the
`openshift/openshift-docs` source with the ROSA HCP conditionals, plus the rendered page links above.

### Consequences

- Good: every VPC is unique and summarisable (per region `/14`, per tier `/16`), so peering, a Transit Gateway
  route table per tier, or a VPN to on-premises can be added without renumbering. Security groups and
  firewall rules can allow a whole tier in one rule.
- Good: no new service or cost. The allocation table lives in this ADR and `config/<env>/*.yaml`.
- Good: the plan maps onto IPAM pools (top-level `10.64.0.0/12` → regional `/14` → tier `/16`) if we adopt IPAM.
- Bad: a manual registry can drift or double-allocate. Mitigation: one row per cluster here, plus the
  validation follow-up below.
- Bad: we reserve three blocks (`10.64.0.0/12`, `10.128.0.0/10`, `172.24.0.0/14`) that the wider organisation
  must keep out of anything these clusters reach. Unique pod/service ranges are a larger footprint than
  Red Hat's single shared default.
- Bad: pod `/15` and service `/19` are smaller than the defaults. If a cluster needs more, it is rebuilt.
- Neutral: the `sandbox` VPC is not deployed today (only `rosa-vpc` and the default VPC exist), so moving it off
  `10.0.0.0/16` costs nothing now. Once a VPC exists, changing `vpc_cidr` **replaces the VPC** (stack `20-network`),
  which requires `make cluster-down` first and `CONFIRM_FOUNDATION_DESTROY=yes`, and is a breaking (`!`) change
  under [ADR-0014](0014-git-workflow-conventional-commits.md).
- Quota (checked 2026-11-30): `sandbox` + `platform` + `workloads` would take the region to 5/5 VPCs (2 in use:
  `rosa-vpc` and the default VPC). Each environment needs **2 Elastic IPs**: one for its NAT gateway (persistent)
  and one for its cluster's public ingress load balancer (while the cluster is up; observed on `idp-sandbox`,
  2026-12-01). The EIP quota (`L-0263D0A3`) was raised from 5 to 10 (approved 2026-12-01; 3 used by
  `rosa-demo1`'s NAT gateways), so all three environments up at once means **9/10**: it fits, with no room for
  a fourth. Request a VPC quota increase, and more EIPs, before any fourth cluster. Moving to per-AZ NAT for HA
  multiplies the NAT share of the EIP need by the AZ count.
- Cost: every VPC has one NAT gateway plus its EIP running 24×7 (about $40/month each in eu-west-2, plus
  $0.05/GB processed), whether or not its cluster is up. Three environments: about $120/month baseline.

### Implementation (for `terraform-engineer`, after acceptance)

1. `config/sandbox/network.yaml`: `vpc_cidr: 10.67.0.0/20`, private `10.67.0.0/22`, public `10.67.12.0/24`.
   No schema change.
2. `config/<env>/cluster.yaml`: add a block such as `networking: { pod_cidr, service_cidr, host_prefix }`,
   set from the allocation table. Update `config/schema/cluster.schema.json` (CIDR pattern; `host_prefix` integer)
   and `docs/configuration.md` in the same change. Making the keys required forces every new environment to
   take a slot from this plan instead of silently using defaults.
3. `stacks/40-cluster`: pass `pod_cidr`, `service_cidr` and `host_prefix` to the `rosa-cluster-hcp` module
   (it already accepts them). Add `config_guard` preconditions: pod and service CIDRs don't overlap the VPC CIDR
   or each other, and don't contain `172.20.0.1`, `100.64.0.0/16`, `100.88.0.0/16` or `169.254.0.0/17`.
4. Optional follow-up: a precondition or pre-commit check that each `config/*/network.yaml` `vpc_cidr` lies inside
   `10.64.0.0/12` and that no two environments overlap.
5. `config/platform/` and `config/workloads/` get the rows above when those environments are created.
6. When this ADR is accepted, update the "VPC 10.0.0.0/16" diagram in `docs/architecture/overview.md` and point
   "Adding an environment" in `docs/configuration.md` at this ADR.

## Pros and cons of the options

### Option 1: reuse the defaults in every isolated VPC

- Good: zero planning; matches Red Hat's defaults and examples.
- Bad: clusters can never be peered or attached to one Transit Gateway route domain; private GitOps would need
  PrivateLink per cluster or public endpoints forever.
- Bad: already collides with `rosa-vpc`. Rejected.

### Option 2: unique `/16` per cluster

- Good: simple mental model (`10.N.0.0/16` = cluster N); same size as the ROSA default.
- Bad: 16 clusters exhaust a `/12`; claims large chunks of `10.0.0.0/8` the organisation may already use.
- Bad: no tier or region structure, so no route or firewall summarisation.

### Option 3: hierarchical plan in git (chosen)

- Good: unique, summarisable, cheap, and reviewable in PRs; fits the YAML-config model.
- Bad: manual bookkeeping; correctness relies on review and validation checks.

### Option 4: AWS VPC IPAM

- Good: authoritative allocation, overlap prevention and auditing across accounts and regions; integrates with
  AWS Organizations, which fits the Control Tower setup.
- Bad: private IPv4 pools need the **Advanced Tier**, billed per active IP per hour
  ([pricing](https://aws.amazon.com/vpc/pricing/)); a new provider surface and organisation-level setup that
  one account and three VPCs don't justify yet.
- Bad: covers VPC CIDRs only; pod and service CIDRs would still be tracked here.

### Sub-option A: default pod/service CIDRs everywhere

- Good: Red Hat's recommendation; only two ranges for the organisation to keep clear.
- Bad: rules out non-Globalnet Submariner and makes cross-cluster flows ambiguous; reversing it means rebuilding clusters.

### Sub-option B: unique per cluster (chosen)

- Good: keeps flat multi-cluster networking possible; costs only config.
- Bad: larger reserved footprint; smaller per-cluster pod/service ranges than default.

### Sub-option C: defaults now, Globalnet later

- Good: nothing to decide now.
- Bad: Globalnet adds NAT complexity, is set cluster-set-wide and has known limits (for example disaster-recovery
  storage replication); availability depends on the ACM version.

## More information

What would change this decision:

- The corporate address plan already uses part of `10.64.0.0/12`, `10.128.0.0/10` or `172.24.0.0/14`: move the
  affected block as a whole (the structure stays) **before** the platform or workloads cluster is created.
- Several AWS accounts, a central network team, or more than about 10 VPCs: adopt IPAM (Advanced Tier) using
  this hierarchy as the pool layout, in a superseding ADR.
- Pod/service space is needed elsewhere: fall back to sub-option A for new clusters plus Globalnet.

Resolved (2026-11-30):

- **Workloads cluster tier:** the first workloads cluster is **non-prod** (`10.65.0.0/20`).
- **Names:** `platform` and `workloads` are the `config/<env>/` names.
- **Regions:** `eu-west-2` only for now; no second region or DR. The reserved region blocks stay unallocated.
- **AZs and HA:** **single-AZ** (eu-west-2a) for `sandbox`, `platform` and `workloads`, with one NAT gateway per
  VPC. Cost reduction is preferred over HA and DR until the IDP proves its value and becomes a production product.
  Each `/20` keeps its AZ b/c subnets reserved, so moving to 3 AZs later adds subnets (stack 20) and machine pools
  without renumbering. Triggers for that move are in [ADR-0016](0016-cluster-sizing-and-cost.md).

Open questions for the user:

1. **Corporate and other AWS ranges.** Which ranges are used on-premises, over VPN/Direct Connect, and in other
   AWS accounts in the organisation? Is there a central IPAM or network team that must allocate from its own plan?
2. **Further workload environments.** How many (dev/test/prod) are expected, and will any be in separate AWS accounts?
3. **Private clusters.** Will the platform and workload clusters become private (API and ingress)? If yes,
   connectivity (Transit Gateway vs peering) and private DNS need their own ADR.
4. **Capacity.** Is 256 nodes and 8,192 services per cluster enough for the workloads cluster, or should it get a
   `/14` pod CIDR and a larger service range?

Related: [ADR-0004](0004-layered-stacks-and-state-split.md) (stack 20 is persistent per environment),
[ADR-0007](0007-coexist-with-existing-rosa.md) (don't touch `rosa-demo1`),
[ADR-0010](0010-vpc-module-choice.md) (VPC module).

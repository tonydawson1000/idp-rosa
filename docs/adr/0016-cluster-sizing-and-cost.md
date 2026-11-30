# 0016 Size ROSA HCP clusters for minimum cost until the IDP is a production product

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

Phase 3 adds two long-lived ROSA HCP clusters, `platform` (the IDP itself: for example Developer Hub/Backstage,
OpenShift GitOps/Argo CD, OpenShift Pipelines/Tekton) and `workloads` (non-prod apps the IDP deploys), next
to the daily-cycled `sandbox` ([ADR-0015](0015-network-address-plan.md)). The IDP has not yet proven its
value, so spend has to stay as low as ROSA HCP allows. ROSA has no hibernation, so a long-lived cluster bills
its cluster fee and its workers around the clock.

How many workers of which type does each environment run, in how many AZs, and what are the triggers to move
to an HA footprint?

## Decision drivers

- **Cost first.** The user's decision (2026-11-30): cost reduction is preferred over HA and DR until the IDP
  proves value and becomes a production product.
- **ROSA HCP minimums.** At least 2 workers per cluster; at least one untainted pool with 2 or more replicas.
  Multi-AZ needs at least 3 workers (a multiple of the private subnet count).
- **No infra nodes on HCP.** Monitoring, registry and ingress run on the workers, and about 1 vCPU / 1 GiB per
  node is reserved, so the smallest offered types are too small to host an IDP.
- **No hibernation.** Stopping worker EC2 by hand is unsupported; scale-to-zero only applies to extra pools and
  is not a substitute for hibernation.
- **Reversibility.** Machine type, pool count and AZ count must be changeable later without renumbering
  (ADR-0015 already reserves AZ b/c subnets in every `/20`).
- **Boring and supported.** x86 images work everywhere in the OpenShift operator catalogue; arm64 needs checking.

## Considered options

1. **2 × m6a.xlarge default pool per cluster, single-AZ, plus small autoscaling extra pools where needed**
2. 3 × m6a.xlarge default pool (single-AZ for now; the node count a 3-AZ layout would need)
3. 2 × m6a.2xlarge (8 vCPU / 32 GiB) default pool
4. 2 × m6g.xlarge (Graviton, arm64)
5. 2 × r6a.xlarge (memory-optimised, 4 vCPU / 32 GiB)
6. Burstable t-family or the smallest offered type (m8i-flex.large, 2 vCPU / 8 GiB)

## Decision outcome

Chosen option: **1**, because it is the cheapest footprint ROSA HCP supports that can still hold the IDP
stack, and every step up (third node, bigger type, more AZs) is a config change rather than a rebuild.
For `platform`, a tainted `ci` pool that autoscales from 0 to 2 absorbs build bursts instead of paying for a
third always-on node (option 2, about $1,153/month including NAT, against about $855 idle).

### Sizing per environment

All three: `eu-west-2` only, single-AZ (`eu-west-2a`), workers **m6a.xlarge** (4 vCPU / 16 GiB, x86/AMD),
default 300 GiB gp3 root disk, one NAT gateway per VPC.

| Env | AZs | Default pool | Extra pool (min→max, taint) | Schedule | Est. $/month incl. NAT |
|---|---|---|---|---|---|
| `sandbox` | 1 | 2 × m6a.xlarge, fixed | none | ~10 h × 22 days (destroyed and recreated daily) | ~$286 ($246 cluster + $40 NAT) |
| `platform` | 1 | 2 × m6a.xlarge, fixed | `ci`: m6a.xlarge, 0→2, taint `pool=ci:NoSchedule`, label `pool=ci` | 24×7 | ~$855 idle; ~$945 with one build node for 220 h; up to ~$1,452 if both CI nodes run 24×7 |
| `workloads` | 1 | 2 × m6a.xlarge, fixed | `apps`: m6a.xlarge, 0→3, untainted, label `pool=apps`, **added when real apps arrive** | 24×7 | ~$855; up to ~$1,750 if `apps` runs 3 nodes 24×7 |

Baseline for all three: about **$2,000/month**, plus CI and app pool hours, NAT data processing ($0.05/GB),
data transfer and flow logs. The `workloads` VPC's NAT gateway needs the pending Elastic IP quota increase
(to 10 in `eu-west-2`) first, see ADR-0015.

### Starting OpenShift version

All three environments start on **4.22.20**, the version of the Black Belt reference cluster `rosa-demo1`,
so behaviour can be compared like for like. Checked 2026-11-30 (`rosa list versions --hosted-cp`): the stable
default is 4.22.22, and `rosa list upgrades -c rosa-demo1` offers 4.22.22 (recommended) and 4.22.21. On HCP
the hosted control plane is upgraded on request (`rosa upgrade cluster --control-plane` or the RHCS provider);
it isn't upgraded automatically. Starting one patch behind lets us rehearse a Terraform-driven upgrade on
`sandbox` early. Set `openshift_version` per environment in `config/<env>/cluster.yaml`.

### Still to confirm

- **Hours for `platform` and `workloads`:** priced here at 24×7. Cycling them daily like `sandbox` (~220 h)
  would cut each to roughly $286/month, but needs IDP state (for example the Developer Hub database) to survive a
  rebuild. Revisit before those environments are built.
- **Pool label/taint names** `pool=ci` and `pool=apps` are proposals.

### Cost basis

Point-in-time estimates from the [ROSA pricing page](https://aws.amazon.com/rosa/pricing/) and the AWS Price
List API for `eu-west-2`, retrieved 2026-11-30. They record why this option was chosen; check the pricing
pages for current rates before relying on them.

| Component | Rate | Share of a 2 × m6a.xlarge cluster-hour |
|---|---|---|
| ROSA HCP cluster fee (Red Hat) | $0.25/h per cluster | 22% |
| ROSA worker fee (Red Hat) | $0.171 per 4 vCPU-hour → $0.342/h for 2 nodes | 31% |
| m6a.xlarge EC2 | $0.1998/h per node → $0.3996/h | 36% |
| 300 GiB gp3 root disk | ~$0.038/h per node → $0.076/h | 7% |
| Per-cluster network (1-AZ PrivateLink endpoint, NLB, LCU, public IPv4) | ~$0.0485/h | 4% |
| **Total** | **~$1.116/h** | 100% |
| Per-VPC NAT gateway + EIP (bills even when the cluster is down) | ~$40.15/month 24×7, + $0.05/GB | - |

Red Hat fees are about 50–55% of every option below and EC2 about 36%, so **fewer, right-sized nodes beat
cheaper instance families**. One extra m6a.xlarge node (worker fee + EC2 + disk) adds about $0.41/h.

| Option (cluster only, no NAT) | $/h | 730 h (24×7) | 220 h (sandbox) |
|---|---|---|---|
| 2 × m6a.xlarge (chosen) | 1.116 | $815 | $246 |
| 3 × m6a.xlarge | 1.525 | $1,113 | $336 |
| 2 × m6g.xlarge (Graviton) | - | $783 | - |
| 2 × m7i.xlarge (CLI default type) | - | $864 | - |
| 2 × r6a.xlarge | - | $912 | - |
| 2 × m6a.2xlarge | - | $1,356 | - |

### Estimated platform load (assumption, not measured)

| Item | CPU requested | Memory |
|---|---|---|
| Empty ROSA HCP cluster (monitoring, ingress, registry, operators) | ~2.5–3.5 vCPU | ~8–12 GiB |
| IDP components (portal, GitOps, Pipelines operators) | ~3–4 vCPU | ~6–9 GiB |
| Each concurrent build | ~1–2 vCPU | ~2–4 GiB |

Two m6a.xlarge give about 6 vCPU allocatable. That is **tight**: CPU requests run out first, memory limits
are the OOMKill risk, and one node cannot hold everything if the other is lost. Builds therefore go to the
`ci` pool so they cannot starve the portal and GitOps. Measure real usage in the first weeks and revisit.

### Verified facts and assumptions

| Statement | Status | Source |
|---|---|---|
| HCP control plane is always Red Hat-hosted and multi-AZ; machine pools are single-AZ | Verified | [HCP vs Classic](https://github.com/openshift/openshift-docs/blob/main/modules/rosa-hcp-classic-comparison.adoc), [AWS ROSA architecture models](https://docs.aws.amazon.com/rosa/latest/userguide/rosa-architecture-models.html) |
| All ROSA HCP clusters need at least 2 workers; single-AZ minimum 2, multi-AZ minimum 3 (multiple of private subnets) | Verified | [Instance types / sizing policy](https://github.com/openshift/openshift-docs/blob/main/modules/rosa-sdpolicy-instance-types.adoc), [Key features: nodes](https://github.com/openshift/openshift-docs/blob/main/modules/cloud-experts-key-features-rosa-nodes.adoc) |
| At least one untainted pool with 2 or more replicas; sum of autoscaling minimums across untainted pools at least 2 | Verified | [Adding taints (CLI)](https://github.com/openshift/openshift-docs/blob/main/modules/rosa-adding-taints-cli.adoc) |
| Extra pools can autoscale to and from 0; "do not use scale-to-zero as a substitute for hibernation" | Verified | [Autoscaling to and from zero](https://github.com/openshift/openshift-docs/blob/main/modules/hcp-autoscaling-to-from-zero.adoc), [Release notes Q2 2026](https://github.com/openshift/openshift-docs/blob/main/modules/rosa-release-notes-q2-2026.adoc) |
| ROSA has no hibernation; stopping worker EC2 manually is unsupported | Verified | same as above |
| HCP has no infra nodes; monitoring, registry and ingress run on workers; ~1 vCPU / 1 GiB reserved per node | Verified | [AWS compute types](https://github.com/openshift/openshift-docs/blob/main/modules/rosa-sdpolicy-am-aws-compute-types.adoc) |
| Smallest offered type is m8i-flex.large (2 vCPU / 8 GiB); CLI default for HCP is m7i.xlarge | Verified | same as above |
| Graviton (arm64) workers are supported | Verified | [Graviton compute types](https://github.com/openshift/openshift-docs/blob/main/modules/rosa-sdpolicy-am-aws-compute-types-graviton.adoc) |
| Spot instances are supported on HCP machine pools | Verified | [Spot instances on HCP](https://github.com/openshift/openshift-docs/blob/main/modules/rosa-hcp-config-spot-instance-overview.adoc) |
| Prices in the cost tables | Verified 2026-11-30 (will go stale) | [ROSA pricing](https://aws.amazon.com/rosa/pricing/), AWS Price List API |
| `rosa-cluster-hcp` 1.7.7 takes a fixed `replicas` and `worker_disk_size` for the default pool; autoscaling, taints, labels and spot need the `machine-pool` submodule (`autoscaling`, `taints`, `labels`, `aws_node_pool.use_spot_instances`) | Verified | [module variables (v1.7.7)](https://github.com/terraform-redhat/terraform-rhcs-rosa-hcp/blob/v1.7.7/modules/rosa-cluster-hcp/variables.tf), [machine-pool variables (v1.7.7)](https://github.com/terraform-redhat/terraform-rhcs-rosa-hcp/blob/v1.7.7/modules/machine-pool/variables.tf) |
| The `machine-pool` submodule 1.7.7 has no disk-size input, so extra pools get the default root disk | Verified (absence in `variables.tf`); whether the underlying provider resource supports it is not checked | same as above |
| Platform and IDP resource requests in the load table | **Assumed** (estimates, not measured) | - |
| Minimum allowed `worker_disk_size` (we'd aim for ~128 GiB) | **Unverified** | - |
| Changing `worker_disk_size` on an existing cluster replaces the default pool or cluster | **Assumed** (treat as install-time) | - |
| The ROSA worker fee also applies to Spot nodes | **Assumed** | - |
| A 1-year ROSA contract cuts the worker vCPU fee by about 33% | Verified 2026-11-30 | [ROSA pricing](https://aws.amazon.com/rosa/pricing/) |

Red Hat's docs site blocks automated fetching, so product-doc rows were checked against the
`openshift/openshift-docs` source at `main`.

### Consequences

- Good: the smallest supported footprint; about $2,000/month for three environments, of which the sandbox is
  about $286.
- Good: builds are isolated on a tainted pool that costs nothing when idle, so CI bursts don't evict the portal
  or GitOps controllers.
- Good: reversible. Machine type, replica count and extra pools are config values; ADR-0015 keeps AZ b/c subnets
  free for a later 3-AZ layout.
- Bad (**accepted risk, platform**): no node-loss tolerance. If one of the two default nodes fails, or drains
  for an upgrade without enough headroom, the IDP may be partly or fully unavailable until the node is replaced.
  Pods may sit Pending when requests exceed the ~6 vCPU allocatable.
- Bad (**accepted risk, all**): single-AZ workers and a single NAT gateway. An `eu-west-2a` outage takes all three
  clusters' workloads and egress down, even though the control planes stay up. No DR.
- Bad: the platform cluster's CI pool can cost more than option 2 if both CI nodes run 24×7. That is a signal to
  revisit, not a steady state.
- Bad: Red Hat fees dominate, so instance-family tuning saves little; the real lever is node count.

Monitoring this footprint needs (owner: `sre-operator`, before the platform cluster is relied on):

- Alerts on Pending pods older than a few minutes, node CPU and memory **requests** above ~70% of allocatable,
  OOMKilled containers, evictions, and node NotReady.
- A monthly look at `ci` pool node-hours and `make cost-check`; the account-wide budget from stack 10 stays the
  hard stop.
- Requests and limits on every IDP component and Tekton task (a `LimitRange` in build namespaces), and a higher
  `PriorityClass` for portal and GitOps than for builds, so the scheduler sheds builds first.

## Pros and cons of the options

### Option 1: 2 × m6a.xlarge plus small autoscaling pools (chosen)

- Good: minimum supported node count; about $49/month per cluster cheaper than the m7i.xlarge CLI default.
- Good: x86, so every operator and image in the IDP stack works without arm64 checks.
- Bad: tight for the platform cluster and no node-loss tolerance (accepted, see Consequences).

### Option 2: 3 × m6a.xlarge

- Good: survives one node loss; ~9 vCPU allocatable; same node count a 3-AZ layout would need.
- Bad: about $300/month more per cluster, before the IDP has shown value. The `ci` pool gets most of the
  headroom benefit for builds at a lower idle cost.

### Option 3: 2 × m6a.2xlarge

- Good: plenty of headroom (~14 vCPU allocatable) with the same node count.
- Bad: about $1,356/month per cluster; still no node-loss tolerance, so it pays for capacity without fixing the
  main risk. Scaling out beats scaling up here.

### Option 4: 2 × m6g.xlarge (Graviton)

- Good: supported on ROSA HCP; about $32/month (~2–4%) cheaper per cluster.
- Bad: the saving is small because Red Hat fees are per vCPU regardless of architecture, and every IDP image
  (operators, Backstage plugins, build tools, app images) must be arm64 or multi-arch. Not worth the risk yet.

### Option 5: 2 × r6a.xlarge (memory-optimised)

- Good: 32 GiB per node removes most OOM risk.
- Bad: about $912/month per cluster, and CPU requests, not memory, run out first on the estimated load.

### Option 6: burstable t-family or the smallest offered type

- Good: lowest EC2 price.
- Bad: m8i-flex.large (2 vCPU / 8 GiB) loses about half its capacity to the per-node reservation and platform
  pods; the per-vCPU Red Hat fee and cluster fee still apply. Burstable CPU credits make OpenShift
  control-loop behaviour unpredictable. Whether t-family types are offered for HCP was not checked. Rejected.

## More information

### HA and scale-up triggers

Any one of these reopens this decision (a superseding ADR for the AZ change; a config change for node counts):

| Trigger | Response |
|---|---|
| A production or customer-facing workload, or a stated RTO/RPO, depends on a cluster | Move that cluster to 3 AZs (3 or more workers, per-AZ NAT); consider DR |
| The IDP becomes other teams' delivery path (their releases block when it is down) | Move `platform` to 3 AZs, or at least 3 nodes |
| Sustained CPU or memory requests above ~70% of allocatable, or recurring Pending pods | Add a node to the default pool, or raise the extra pool's max |
| OOMKills or evictions of IDP components | Add a node or move to a larger type; recheck requests and limits |
| A node loss or upgrade drain causes an IDP outage | Go to 3 default-pool nodes |
| `ci` pool running near its max for most working hours | Raise the max, consider Spot, or a larger CI type |

Before moving to 3 AZs, confirm how machine pools use subnets added to the VPC after install (not verified
here), and remember the Elastic IP need triples with per-AZ NAT (ADR-0015).

### FinOps levers for later

| Lever | Expected effect | Precondition |
|---|---|---|
| Lower `compute.disk_size_gib` from 300 toward ~128 GiB | ~$16/month per 24×7 node (derived from the gp3 rate above) | Confirm the minimum (unverified); try on `sandbox` first; may need a rebuild for long-lived clusters |
| Spot for the `ci` pool | EC2 share of CI nodes drops; builds must tolerate interruption | Tekton retries in place; worker fee still assumed to apply |
| 1-year ROSA contract | ~33% off the worker vCPU fee (~$80/month per 2-node cluster) | Sizing stable for at least a few months |
| Compute Savings Plans | Discount on the EC2 share | Same; check current rates |
| Graviton | ~2–4% | All IDP and app images confirmed arm64 or multi-arch |
| Destroy `20-network` for the sandbox during long breaks | ~$40/month per idle VPC | Existing runbooks ([Cost check](../runbooks/cost-check.md)) |

### Implementation (for `terraform-engineer`)

1. **Config shape** (`config/<env>/cluster.yaml`), update `config/schema/cluster.schema.json` and
   `docs/configuration.md` in the same change:

    ```yaml
    compute:
      machine_type: m6a.xlarge
      replicas: 2
      disk_size_gib: 300 # root disk for the default pool; integer, minimum to be confirmed
    machine_pools: # optional, default []
      - name: ci # ^[a-z]([a-z0-9-]{0,13}[a-z0-9])?$ (check the ROSA name limit)
        machine_type: m6a.xlarge
        min_replicas: 0
        max_replicas: 2
        taints:
          - key: pool
            value: ci
            effect: NoSchedule # NoSchedule | PreferNoSchedule | NoExecute
        labels:
          pool: ci
        spot: false
    ```

2. **Stack `40-cluster`:** pass `compute.disk_size_gib` to `worker_disk_size` on `rosa-cluster-hcp`. Add one
   `terraform-redhat/rosa-hcp/rhcs//modules/machine-pool` call per `machine_pools` entry (`for_each` on name),
   **version 1.7.7** to match the cluster module: `cluster_id` from the cluster module, `openshift_version` from
   config, `subnet_id` = the first private subnet from stack 20, `autoscaling = { enabled = true, min_replicas,
   max_replicas }`, `taints` (map `effect` to `schedule_type`), `labels`, and `aws_node_pool = { instance_type,
   tags = local.tags, use_spot_instances = spot }`. Consider `ignore_deletion_error = true` so the daily
   `sandbox` destroy is never blocked by pool deletion order.
3. **`config_guard` preconditions:** `max_replicas >= min_replicas >= 0`; unique pool names; `compute.replicas >= 2`
   (the default pool is the untainted pool with 2 or more replicas); fail with a message naming the file and key.
4. **Values per environment:**

    | File | `compute` | `machine_pools` |
    |---|---|---|
    | `config/sandbox/cluster.yaml` | `m6a.xlarge`, `replicas: 2`, `disk_size_gib: 300` | `[]` |
    | `config/platform/cluster.yaml` | `m6a.xlarge`, `replicas: 2`, `disk_size_gib: 300` | `ci`: 0→2, taint `pool=ci:NoSchedule`, label `pool=ci`, `spot: false` |
    | `config/workloads/cluster.yaml` | `m6a.xlarge`, `replicas: 2`, `disk_size_gib: 300` | `[]` now; add `apps`: 0→3, no taint, label `pool=apps` when real apps arrive |

5. Update the sandbox row of `docs/runbooks/cost-check.md` to mention extra machine pools, and run the
   `finops-analyst` and `sre-operator` reviews on the plan before anything is applied.

Related: [ADR-0002](0002-rosa-hcp-over-classic.md) (HCP, minimum 2 workers),
[ADR-0004](0004-layered-stacks-and-state-split.md) (stack 40 is the daily layer),
[ADR-0006](0006-yaml-config-as-code.md) (values in YAML),
[ADR-0015](0015-network-address-plan.md) (single-AZ networks, NAT and EIP quota).

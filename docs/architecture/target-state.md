# Target state: where we are heading

This page shows the **end state** of the ROSA HCP installs in the `ROSATrial` AWS account (`eu-west-2`) that
this repo is building towards, and what is in place today. Use it to see the whole picture before changing
networking, sizing or adding an environment. The detailed reasoning lives in the linked ADRs.

![Target state of the ROSA HCP installs in the ROSATrial account](img/target-state.png)

The diagram is generated from code: `scripts/diagrams/target_state.py`, using the open-source
[`diagrams`](https://diagrams.mingrammer.com/) library and AWS's official
[Architecture Icons](https://aws.amazon.com/architecture/icons/) package, including the Red Hat OpenShift Service on
AWS icon. To change it, edit the script and run `make diagrams` (see [Updating the diagram](#updating-the-diagram)).

| In the diagram | Meaning |
|---|---|
| Red line | A hosted control plane reaching its cluster's workers through a VPC endpoint (AWS PrivateLink) |
| Dark line | Provisioning: Terraform drives Red Hat (through the RHCS service account) and AWS |
| Dotted grey line | Cluster traffic: ingress load balancer → workers, workers → NAT gateway → internet |
| Blue line | Developers reaching Developer Hub on the `platform` cluster |
| Grey dashed box | Not part of a cluster VPC: flow logs and a possible future Transit Gateway |

## What we want

Three ROSA HCP clusters, each in its own VPC, sharing one set of account-wide resources:

| Environment | Purpose | VPC (machine CIDR) | Workers | Lifecycle |
|---|---|---|---|---|
| `platform` | The IDP itself: Developer Hub (Backstage), OpenShift GitOps (Argo CD), OpenShift Pipelines (Tekton) | `10.64.0.0/20` | 2 × m6a.xlarge default pool, plus a tainted `ci` pool that autoscales 0→2 | Long-lived (24×7 or daily cycle: to confirm) |
| `workloads` | Non-prod applications that the IDP deploys to with GitOps | `10.65.0.0/20` | 2 × m6a.xlarge default pool, plus an `apps` pool 0→3 once real apps arrive | Long-lived (24×7 or daily cycle: to confirm) |
| `sandbox` | Experiments and rehearsals (upgrades, Terraform changes) | `10.67.0.0/20` | 2 × m6a.xlarge default pool | Destroyed and recreated daily |

Common to all three:

- **ROSA with hosted control planes.** Red Hat runs each control plane in its own account, multi-AZ.
  Workers in our VPCs reach it through a PrivateLink VPC endpoint
  ([ADR-0002](../adr/0002-rosa-hcp-over-classic.md)).
- **Cost before HA** until the IDP proves its value: one AZ (`eu-west-2a`), one NAT gateway per VPC,
  smallest supported worker count ([ADR-0016](../adr/0016-cluster-sizing-and-cost.md)).
- **Non-overlapping address plan.** Unique VPC, pod and service CIDRs per cluster, so the VPCs can later be
  connected privately without renumbering ([ADR-0015](../adr/0015-network-address-plan.md)).
- **Public clusters for now.** The API and default ingress are reachable from the internet. Developers use the
  Developer Hub portal on `platform`, and Argo CD on `platform` deploys to `workloads` through its API.
- **One Terraform layer per lifecycle** ([ADR-0004](../adr/0004-layered-stacks-and-state-split.md)):

| Layer | What the diagram shows | Scope |
|---|---|---|
| `00-bootstrap` | S3 state bucket + access-log bucket | once per account |
| `010-account-roles` | `idp-HCP-ROSA-*` account roles, AWS Budget, S3 Block Public Access, IAM Access Analyzer | once per account |
| `020-network` | VPC, public + private subnet, NAT gateway + EIP, flow logs | per environment |
| `030-cluster-iam` | operator roles `idp-<env>-*`, managed OIDC config, Crossplane S3 provider role | per environment |
| `500-cluster` | hosted control plane, machine pools, admin password in Secrets Manager | per environment |

The OCM role `ManagedOpenShift-OCM-Role-*`, which links the account to Red Hat, stays in the account untouched
([ADR-0031](../adr/0031-own-the-whole-aws-account-except-the-ocm-role.md)). `10.0.0.0/16`, the ROSA CLI's default
machine CIDR, stays out of the address plan ([ADR-0015](../adr/0015-network-address-plan.md)).

## Where we are today

| Item | Status |
|---|---|
| Repo, stacks, config, docs, guardrails | Done |
| `sandbox` config (network, sizing, version) and account budget | Done |
| Elastic IP quota raised to 10 in `eu-west-2` (needed for the third NAT gateway) | Done |
| `00-bootstrap` (state bucket) | Applied |
| Foundation (`10`, `20`, `30`) for `sandbox` | Applied |
| `sandbox` cluster (`40`): full up, verify, down cycle | Proven (about 16 minutes up, 14 down); cycled daily |
| GitOps on `sandbox` (`make gitops-up` / `gitops-down`, [ADR-0020](../adr/0020-gitops-bootstrap.md)) | Built; OpenShift GitOps 1.22 |
| `platform` and `workloads` environments (`config/platform/`, `config/workloads/`) | Not started |

Keep this table current when a layer is applied or an environment is added.

## Not decided yet

These are drawn as options or marked "to confirm" in the diagram. Each needs a decision (an ADR) before it is built:

- **Running hours for `platform` and `workloads`:** 24×7, or cycled daily like `sandbox`. Daily cycling
  needs IDP state (for example the Developer Hub database) to survive a rebuild
  ([ADR-0016](../adr/0016-cluster-sizing-and-cost.md)).
- **Private clusters and private connectivity:** a Transit Gateway in the reserved network-services range
  `10.64.240.0/20` for a private workloads API, shared services or on-premises access
  ([ADR-0015](../adr/0015-network-address-plan.md)). It is shown dashed because it isn't planned yet.
- **Corporate address ranges:** confirm that nothing the clusters must reach uses `10.64.0.0/12`,
  `10.128.0.0/10` or `172.24.0.0/14`.
- **Identity:** htpasswd now, an OIDC identity provider later ([ADR-0008](../adr/0008-htpasswd-now-oidc-later.md)).
- **CI/CD for the Terraform itself** ([ADR-0011](../adr/0011-ci-cd-platform.md)).
- **When to move to HA:** multi-AZ workers, a NAT gateway per AZ, or a separate production account.

## Updating the diagram

Change the diagram whenever an ADR, the address plan or the sizing changes.

1. Install Graphviz and Python's venv support once (`dot` must be on `PATH`). On Windows, run these inside the
   WSL2 Ubuntu terminal:

    ```bash
    # macOS
    brew install graphviz
    # Debian, Ubuntu, WSL2
    sudo apt-get install -y graphviz python3-venv
    # Fedora, RHEL
    sudo dnf install -y graphviz
    ```

2. Edit `scripts/diagrams/target_state.py`.
3. Regenerate the image:

    ```bash
    make diagrams
    ```

    The first run creates a local virtualenv `.venv-diagrams/` with the pinned `diagrams` version from
    `scripts/diagrams/requirements.txt`. It also downloads AWS's icon package once (about 14 MB), checks it
    against the SHA-256 pinned in the script and caches it in `.cache/aws-icons/`. Both folders are git-ignored:
    AWS's icon terms allow using the icons in diagrams, not redistributing them, so the icons are never committed.

4. Check `docs/architecture/img/target-state.png`, then commit the script and the image together.

To move to a newer icon release, update `ICON_RELEASE`, `ICON_URL` and `ICON_SHA256` in the script (the URL is on
the [Architecture Icons](https://aws.amazon.com/architecture/icons/) page) and check that every icon path still exists.

Never put account ids, emails or other private values in the diagram: treat the repo as readable by anyone.

# Target state: where we are heading

This page shows the **end state** of the ROSA HCP installs in the `ROSATrial` AWS account (`eu-west-2`) that
this repo is building towards, and what is in place today. Use it to see the whole picture before changing
networking, sizing or adding an environment. The detailed reasoning lives in the linked ADRs.

![Target state of the ROSA HCP installs in the ROSATrial account](img/target-state.png)

The diagram is generated from code: `scripts/diagrams/target_state.py`, using the open-source
[`diagrams`](https://diagrams.mingrammer.com/) library with the official AWS architecture icons. To change
it, edit the script and run `make diagrams` (see [Updating the diagram](#updating-the-diagram)).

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
| `10-account-roles` | `idp-HCP-ROSA-*` account roles, AWS Budget | once per account |
| `20-network` | VPC, public + private subnet, NAT gateway + EIP, flow logs | per environment |
| `30-cluster-iam` | operator roles `idp-<env>-*`, managed OIDC config | per environment |
| `40-cluster` | hosted control plane, machine pools, admin password in Secrets Manager | per environment |

The pre-existing `rosa-demo1` cluster, its `rosa-vpc` (`10.0.0.0/16`) and the `ManagedOpenShift-*` roles stay
in the account untouched ([ADR-0007](../adr/0007-coexist-with-existing-rosa.md)).

## Where we are today

| Item | Status |
|---|---|
| Repo, stacks, config, docs, guardrails | Done |
| `sandbox` config (network, sizing, version) and account budget | Done |
| Elastic IP quota raised to 10 in `eu-west-2` (needed for the third NAT gateway) | Done |
| `00-bootstrap` (state bucket) | Planned, not applied yet |
| Foundation (`10`, `20`, `30`) and `sandbox` cluster (`40`) | Not started |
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

1. Install Graphviz once (`dot` must be on `PATH`):

    ```bash
    # macOS
    brew install graphviz
    # Debian, Ubuntu, WSL2
    sudo apt-get install -y graphviz
    # Fedora
    sudo dnf install -y graphviz
    ```

2. Edit `scripts/diagrams/target_state.py`.
3. Regenerate the image. The first run creates a local virtualenv `.venv-diagrams/` (git-ignored) with the
   pinned `diagrams` version from `scripts/diagrams/requirements.txt`:

    ```bash
    make diagrams
    ```

4. Check `docs/architecture/img/target-state.png`, then commit the script and the image together.

Never put account ids, emails or other private values in the diagram: the repo is public.

# Architecture decision records

Decisions are recorded in [MADR](https://adr.github.io/madr/) format ([ADR-0001](0001-record-architecture-decisions.md)).
Create a new one from [the template](0000-template.md) with the next free number. In Claude Code, use the `new-adr` skill.

| ADR | Title | Status |
|---|---|---|
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions | Accepted |
| [0002](0002-rosa-hcp-over-classic.md) | Use ROSA with Hosted Control Planes | Accepted |
| [0003](0003-terraform-rhcs-provider.md) | Provision with Terraform and the RHCS provider | Accepted |
| [0004](0004-layered-stacks-and-state-split.md) | Split infrastructure into lifecycle layers | Accepted (amended by 0030) |
| [0005](0005-s3-remote-state-native-locking.md) | Remote state in S3 with native locking | Accepted |
| [0006](0006-yaml-config-as-code.md) | Configuration as YAML, read by Terraform | Accepted |
| [0007](0007-coexist-with-existing-rosa.md) | Coexist with the pre-existing ROSA setup | Superseded by 0031 |
| [0008](0008-htpasswd-now-oidc-later.md) | htpasswd admin now, SSO later | Accepted |
| [0009](0009-docs-as-code-techdocs.md) | Docs as code, TechDocs-ready | Accepted |
| [0010](0010-vpc-module-choice.md) | Use terraform-aws-modules/vpc | Accepted |
| [0011](0011-ci-cd-platform.md) | CI/CD platform | Proposed |
| [0012](0012-repository-strategy.md) | Split the IDP into repositories by lifecycle and owner, starting with three | Accepted |
| [0013](0013-workstation-platform-support.md) | Support macOS, Linux and Windows via WSL2 | Accepted |
| [0014](0014-git-workflow-conventional-commits.md) | Git workflow: Conventional Commits, squash merge, signed commits | Superseded by 0018 |
| [0015](0015-network-address-plan.md) | Allocate cluster networks from a hierarchical, non-overlapping address plan | Proposed |
| [0016](0016-cluster-sizing-and-cost.md) | Size ROSA HCP clusters for minimum cost until the IDP is a production product | Accepted |
| [0017](0017-budget-alerting.md) | Account budget on gross cost, alert recipients out of git | Accepted |
| [0018](0018-git-host-neutral-workflow.md) | Keep the Git workflow independent of the git host | Accepted |
| [0019](0019-keep-crossplane-resources-across-rebuilds.md) | Keep Crossplane-managed resources across cluster rebuilds; purge only on request | Accepted |
| [0020](0020-gitops-bootstrap.md) | Bootstrap OpenShift GitOps with a pinned, scripted up/down layer | Accepted (amended by 0021) |
| [0021](0021-argocd-controller-rights-and-account-specific-objects.md) | Grant Argo CD extra rights, and apply account-specific objects, from the bootstrap only | Accepted (amended by 0023) |
| [0022](0022-crossplane-install-provider-and-aws-identity.md) | Install Crossplane v2 through Argo CD, with the community S3 provider and a web-identity role | Accepted (amended by 0023) |
| [0023](0023-argocd-aggregated-rights-admission-guardrail-and-derived-role-arn.md) | Give Argo CD only aggregated rights, guard them with an admission policy, and derive the provider role ARN | Accepted |
| [0024](0024-account-guardrails-and-bucket-cost-visibility.md) | Keep account guardrails in stack 10, and make Crossplane buckets visible on cost | Accepted |
| [0025](0025-azure-resource-groups-through-crossplane-with-workload-identity.md) | Reach Azure through Crossplane with workload identity federation, starting with resource groups | Accepted (amended by 0030) |
| [0026](0026-aws-virtual-machines-through-a-crossplane-golden-path.md) | Provide AWS virtual machines through a Crossplane golden-path API | Proposed (amended by 0030) |
| [0027](0027-azure-virtual-machines-through-a-crossplane-golden-path.md) | Provide Azure virtual machines through a Crossplane golden-path API | Proposed (amended by 0030) |
| [0028](0028-adopt-aws-vms-after-a-rebuild-by-tag-lookup-at-gitops-up.md) | Adopt AWS golden-path VMs after a rebuild by looking up their IDs by tag at gitops-up | Accepted |
| [0029](0029-request-every-golden-path-resource-through-a-team-request-api.md) | Request every golden-path resource through a team request API | Accepted |
| [0030](0030-number-stacks-in-bands-and-give-crossplane-one-stack-per-cloud.md) | Number stacks in bands, and give Crossplane one stack per cloud | Accepted |
| [0031](0031-own-the-whole-aws-account-except-the-ocm-role.md) | Own the whole AWS account, except the OCM role | Accepted |

# 0021 Grant Argo CD extra rights, and apply account-specific objects, from the bootstrap only

- **Status:** Accepted; amended by [0023](0023-argocd-aggregated-rights-admission-guardrail-and-derived-role-arn.md)
- **Date:** 2026-12-07
- **Deciders:** platform engineering

## Context and problem statement

[ADR-0020](0020-gitops-bootstrap.md) says the default Argo CD instance's controller "has broad cluster rights" and
that the projects limit what applications can deploy. Crossplane is the first component that needs Argo CD to deploy
kinds beyond namespaces and config maps, so we checked the controller's actual rights on `idp-sandbox` (OpenShift
GitOps v1.22.5, `oc auth can-i --as` the controller's service account):

| Can it... | Answer | Through |
|---|---|---|
| Read everything | Yes | `*/*` get, list, watch |
| Create Deployments, Secrets, CRDs or webhooks (in namespaces it doesn't manage) | **No** | Not granted |
| Create namespaces and config maps | Yes | Core rules |
| Create, `bind` and `escalate` any Role or ClusterRole | **Yes** | `rbac.authorization.k8s.io/*` |
| Install operators | **Yes** | `operators.coreos.com/*` |
| Change cluster configuration (OAuth, identity providers) | **Yes** | `config.openshift.io/*` |
| Change users and groups (for example `cluster-admins`) | **Yes** | `user.openshift.io/*` |
| Change Argo CD's own projects | **Yes** | Rights in its own namespace |

So the controller can't deploy most workloads directly, but it could grant itself cluster-admin. ADR-0020 was right
that the controller is effectively all-powerful, and that the projects are the control. This ADR makes that precise
and decides how to add the rights Crossplane needs.

A second problem: some objects need values that must not be in our public repositories. The first is the AWS IAM role
ARN for Crossplane's AWS provider, which contains the account ID.

## Decision drivers

- Nothing synced from git may widen Argo CD's own rights, projects or the cluster's identity setup
- Every right is granted as code, reviewed, and reproducible on each daily rebuild
- No account IDs, ARNs or other private values in git
- Least privilege where the platform controls it, honesty about where it doesn't

## Considered options

1. **Bootstrap-owned rights and account-specific objects**: the bootstrap (`make gitops-up`) applies extra controller
   rights and objects carrying private values; Argo CD only refers to them by name
2. Argo CD manages its own extra rights and private values (from git, or from a secrets tool)
3. A dedicated Argo CD instance with a hand-built, minimal role instead of the default instance

## Decision outcome

Chosen option: **1**.

**Controller rights.** The bootstrap turns on the operator's aggregated cluster roles for the instance
(`aggregatedClusterRoles: true`) and adds, in `idp-gitops/bootstrap/<cluster>/argocd/`, one ClusterRole per component
labelled for aggregation into the controller. Each lists exactly the kinds that component needs (for Crossplane:
Deployments, Services, Secrets and service accounts in `crossplane-system`, its CRDs, webhooks, and its package
kinds). Only the bootstrap may apply these roles: every project denies ClusterRoles carrying the aggregation label, so
an application can never widen the controller.

**Projects stay the main control.** Because the controller can escalate, the projects must deny the kinds that would
let it: RBAC (except the exact kinds a component's project lists), `operators.coreos.com`, `config.openshift.io`,
`user.openshift.io`, and Argo CD's own kinds. New projects copy that deny list. Every project change is reviewed as a
security-relevant change.

**Account-specific objects.** An object that needs a private value (first: Crossplane's `DeploymentRuntimeConfig`,
which carries the provider role's ARN) is rendered by `make gitops-up` from Terraform outputs and applied by the
bootstrap. Git holds a template without the value. Argo CD's applications refer to the object by name and never
manage it.

### Consequences

- Good: the ADR-0020 statement is now precise, and the real control (projects plus bootstrap-only roles) is explicit.
- Good: no account ID reaches git; the bootstrap already has AWS and cluster-admin access.
- Good: adding a component's rights is a small, reviewable ClusterRole in the bootstrap.
- Bad: the default role's broad rules (RBAC, operators, cluster configuration, users) remain, because the operator
  owns that role. A dedicated instance (option 3) would remove them; revisit when tenants get their own scope.
- Bad: a component now needs a bootstrap change as well as its manifests, and `gitops-up` must run for a rights
  change to take effect.
- Bad: objects the bootstrap applies are not reconciled by Argo CD; drift is fixed by re-running `make gitops-up`.

## Pros and cons of the options

### Option 1: bootstrap-owned

- Good: Argo CD can't change what limits Argo CD.
- Good: uses the operator's supported aggregation mechanism.
- Bad: two owners for one component (bootstrap for rights and private values, Argo CD for the rest).

### Option 2: Argo CD manages its own rights and private values

- Good: one owner, full reconciliation.
- Bad: a merge could widen the controller's rights; private values need a secrets tool we don't have yet.

### Option 3: dedicated instance with a minimal role

- Good: removes the default role's escalation paths.
- Bad: more to build and run for the MVP; we'd maintain the role ourselves.

## More information

- Corrects the controller-rights statement in [ADR-0020](0020-gitops-bootstrap.md) and the matching row in
  [Security exceptions](../architecture/security-exceptions.md).
- Red Hat docs: [Customizing permissions by creating aggregated cluster roles](https://docs.redhat.com/en/documentation/red_hat_openshift_gitops/1.16/html/declarative_cluster_configuration/customizing-permissions-by-creating-aggregated-cluster-roles).
- To check during implementation: whether aggregated mode also lets us drop the default role's RBAC, operator and
  cluster-configuration rules. If it does, record it as a follow-up decision.
- Verify after each change with `oc auth can-i <verb> <kind> --as system:serviceaccount:openshift-gitops:openshift-gitops-argocd-application-controller`.

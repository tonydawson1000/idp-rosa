# 0023 Give Argo CD only aggregated rights, guard them with an admission policy, and derive the provider role ARN

- **Status:** Accepted
- **Date:** 2026-12-08
- **Deciders:** platform engineering

## Context and problem statement

[ADR-0021](0021-argocd-controller-rights-and-account-specific-objects.md) grants Argo CD's controller extra rights
through aggregated cluster roles, and relies on the Argo CD projects to stop an application from widening those
rights. Building Crossplane ([ADR-0022](0022-crossplane-install-provider-and-aws-identity.md)) showed three things
ADR-0021 didn't know:

- **Argo CD projects can't filter by label or by binding subject.** They allow or deny a kind, not "a ClusterRole
  without the aggregation label" or "a binding that doesn't name Argo CD". So the projects alone can't enforce
  ADR-0021's main rule.
- **Aggregated mode empties the default controller role.** The operator source (`configureAggregatedClusterRole`)
  replaces the role's rules with an aggregation rule. The controller keeps a read-only role, and gets only what roles
  labelled `argocd/aggregate-to-admin: "true"` and `app.kubernetes.io/managed-by: openshift-gitops` add. This
  removes the escalation rights ADR-0021 listed (RBAC with `bind` and `escalate`, operators, cluster configuration,
  users and groups), and means the rights Argo CD uses today (namespaces, config maps) must be granted again.
- **Installing the Crossplane chart needs `escalate` and `bind`.** Chart 2.5.0 contains no CRDs, webhooks or
  namespace (Crossplane creates its own at runtime), but it does contain 12 ClusterRoles, one of which
  (`crossplane-rbac-manager`) may itself grant any role. Kubernetes lets the controller create a role only if it
  holds every right in it, or has `escalate`. Binding the rbac-manager role to Argo CD's own service account would
  hand Argo CD full rights.

ADR-0021 also says the bootstrap renders the provider's role ARN "from Terraform outputs", which would make
`make gitops-up` run Terraform.

## Decision drivers

- Nothing synced from git may widen Argo CD's rights, change what limits Argo CD, or reach cluster-admin
- Least privilege, enforced by the cluster itself, not by review alone
- No new component for the MVP; the guardrail must not be able to block the cluster if something is down
- `make gitops-up` stays fast and independent of Terraform state; no account ID in git or in output

## Considered options

Guardrail: **G1** a built-in `ValidatingAdmissionPolicy` (CEL), applied by the bootstrap; G2 Kyverno now; G3 rely on
the projects and review.

Role ARN: **R1** derive it from the logged-in account ID and the role name in `config/<env>/crossplane.yaml`, then
check the role read-only; R2 read stack 30's Terraform output.

## Decision outcome

Chosen: **G1 and R1**.

**Aggregated rights only.** `aggregatedClusterRoles: true` on the instance. The bootstrap adds, in
`idp-gitops/bootstrap/<cluster>/argocd/`:

| Role | Grants |
|---|---|
| `idp-argocd-controller-platform` (ClusterRole) | Create, change and delete namespaces and config maps |
| `idp-argocd-controller-crossplane` (ClusterRole) | ClusterRoles and bindings; `escalate` only on the chart's 12 ClusterRole names and `bind` only on the 3 its bindings use; Crossplane `Provider` and `Function` packages; the AWS `ClusterProviderConfig` |
| `idp-argocd-controller-crossplane` (Role in `crossplane-system`) | Service accounts, secrets, services and deployments in that namespace only |
| `idp-argocd-controller-smoke-test` (ClusterRole, temporary) | Raw S3 managed resources, for the smoke test |

The bootstrap also owns the `crossplane-system` namespace, so removing Crossplane's applications never removes it.
The chart's role names are re-checked on every chart upgrade.

**Admission guardrail.** A built-in `ValidatingAdmissionPolicy`, `idp-argocd-rbac-guardrails`, applied by the
bootstrap with `failurePolicy: Fail`, matching RBAC requests from any service account in `openshift-gitops`. It
refuses:

1. changing or deleting an RBAC object Argo CD didn't create (no `argocd.argoproj.io/tracking-id` annotation):
   OpenShift's roles, the operator's, and the bootstrap's;
2. roles labelled `argocd/*` or `rbac.authorization.k8s.io/aggregate-to-*`, which would add to Argo CD's own rights
   or to Kubernetes' built-in roles;
3. binding `cluster-admin`;
4. binding anything to Argo CD's own service accounts, or to built-in (`system:`) users and groups.

The policy runs inside the API server, so there is no webhook that can be down. Kyverno is a follow-up after the MVP,
for team-facing policy (required tags, naming, golden-path-only kinds, reports).

**Projects are allow lists.** The `platform` project changes from a deny list to an allow list (namespaces, and
config maps in `idp-system`), so a kind that arrives later, such as Crossplane's AWS resources, is refused until it is
listed. The Crossplane projects are as in ADR-0022, narrowed to what the chart actually contains:
`platform-crossplane-install` no longer needs CRDs or webhooks. A temporary `platform-smoke-test` project allows the
raw S3 kinds in `idp-smoke` only, and is removed with its role once the golden-path API exists.

**Runtime configuration is phase 3 of the bootstrap.** `make gitops-up` applies the three `DeploymentRuntimeConfig`
objects as soon as their kind exists, before it waits for the root application to be healthy (otherwise the provider
can't become healthy, and the wait never ends). Only the S3 provider's runtime configuration carries the role; the
provider family and the function get none. All three replace Crossplane's fixed user and group IDs, so OpenShift's
`restricted-v2` policy assigns them.

**Derived role ARN.** `make gitops-up` builds `arn:aws:iam::<account>:role/<role name>` from the account it is
logged in to and `config/<env>/crossplane.yaml`. Before applying, it checks read-only (`aws iam get-role`) that the
role exists and that its trust names exactly the provider's service account. It validates both values, fills in the
placeholder with a plain string replacement, refuses anything but the expected `DeploymentRuntimeConfig` objects,
and never prints the ARN. This replaces ADR-0021's "from Terraform outputs".

Not done for now: an Argo CD resource exclusion for `ProviderConfigUsage` (ADR-0022). Setting exclusions replaces
the operator's default list, which we would then have to copy and keep current; with a handful of resources it isn't
worth it. Revisit when the number of managed resources grows.

### Consequences

- Good: the controller loses the escalation rights ADR-0021 recorded as a weakness; its rights are now the listed
  roles, all reviewed in one folder.
- Good: ADR-0021's main rule is enforced by the API server, not only by review.
- Good: `gitops-up` needs no Terraform, and checks the role before it uses it.
- Bad: the controller still holds `escalate` and `bind` on the chart's role names, and may create deployments in
  `crossplane-system`, so the pinned chart source is trusted. The install project allows only that source.
- Bad: the policy matches by namespace (`openshift-gitops`) and by Argo CD's tracking annotation; a second Argo CD
  instance or a change of tracking method needs it updated.
- Bad: every new component needs a role in the bootstrap and `gitops-up` to take effect, and the chart's role
  names must be re-checked on each upgrade.
- Bad: CEL policies are less readable than Kyverno's YAML, and produce no reports.

## Pros and cons of the options

### G1: built-in ValidatingAdmissionPolicy

- Good: nothing to install or run; it can't be down; GA in our Kubernetes version.
- Bad: CEL; no mutation, generation or reports.

### G2: Kyverno now

- Good: one policy tool from day one, with reports; part of the BACK stack (Backstage, Argo CD, Crossplane, Kyverno).
- Bad: a new component with its own webhook, rights, ADR and up/down pair; delays the MVP.

### G3: projects and review only

- Good: nothing new.
- Bad: can't express the rule; one merge could give Argo CD cluster-admin.

### R1: derive the ARN

- Good: no Terraform in `gitops-up`; a read-only check confirms the role and its trust.
- Bad: the role name is read from config by both Terraform and the script; they must stay in step (one file).

### R2: Terraform output

- Good: uses exactly what Terraform created.
- Bad: `gitops-up` needs state access and a Terraform `init` of stack 30 on every run.

## More information

- Amends [ADR-0021](0021-argocd-controller-rights-and-account-specific-objects.md) (the label rule's enforcement,
  the escalation rights, the ARN source) and [ADR-0022](0022-crossplane-install-provider-and-aws-identity.md) (the
  install project's kinds, the `ProviderConfigUsage` exclusion).
- Operator docs: [Aggregated roles](https://github.com/argoproj-labs/argocd-operator/blob/master/docs/usage/aggregated_roles.md).
  Kubernetes: [ValidatingAdmissionPolicy](https://kubernetes.io/docs/reference/access-authn-authz/validating-admission-policy/),
  [Privilege escalation prevention](https://kubernetes.io/docs/reference/access-authn-authz/rbac/#privilege-escalation-prevention-and-bootstrapping).
- Verify after `gitops-up`: `oc auth can-i` as the controller before and after, and server-side dry runs as the
  controller that each refused case is refused.
- Follow-up: Kyverno for team-facing policy, after the MVP.

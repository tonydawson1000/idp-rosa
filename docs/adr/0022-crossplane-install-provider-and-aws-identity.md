# 0022 Install Crossplane v2 through Argo CD, with the community S3 provider and a web-identity role

- **Status:** Accepted; amended by [0023](0023-argocd-aggregated-rights-admission-guardrail-and-derived-role-arn.md)
- **Date:** 2026-12-08
- **Deciders:** platform engineering

## Context and problem statement

The MVP golden path is "a pull request creates an S3 bucket": git, then Argo CD ([ADR-0020](0020-gitops-bootstrap.md)),
then Crossplane, then AWS. We need to decide how Crossplane is installed and upgraded, which AWS provider packages we
use, how Crossplane authenticates to AWS without stored keys, and how Crossplane is removed from a running cluster
without deleting AWS resources ([ADR-0019](0019-keep-crossplane-resources-across-rebuilds.md)).

Crossplane v2 changes several things ADR-0019 assumed: composite resources (XRs) and managed resources are
namespaced, claims are gone for v2 definitions, `deletionPolicy` is replaced by management policies, and compositions
need a function package (native patch-and-transform is removed).

## Decision drivers

- Everything as code and rebuilt daily from git with the same versions
- Pinned, reproducible package versions that can still be pulled months from now
- No long-lived AWS keys; the AWS role survives cluster rebuilds; least privilege
- Removing Crossplane, or the cluster, never deletes AWS resources unless a purge is requested (ADR-0019)
- Runs under OpenShift's default security constraints, without extra privileges
- Nothing private (account IDs, ARNs) in the public repositories ([ADR-0021](0021-argocd-controller-rights-and-account-specific-objects.md))

## Considered options

Install: **A1** upstream Helm chart through an Argo CD application; A2 an OperatorHub operator (Upbound Universal
Crossplane); A3 installed by the bootstrap script.

Provider packages: **B1** crossplane-contrib (`xpkg.crossplane.io`); B2 Upbound official (`xpkg.upbound.io`).

AWS identity: **C1** web identity: the provider's service account assumes an IAM role through the cluster's OIDC
provider; C2 static access keys in a Kubernetes secret.

## Decision outcome

Chosen: **A1, B1, C1**.

**Install.** Crossplane is a set of child applications of the cluster's root application, in `idp-gitops`, ordered by
sync waves:

| Wave | Application | What |
|---|---|---|
| 0 | `crossplane` | Upstream Helm chart, pinned version, in `crossplane-system`; fixed user and group IDs cleared for OpenShift |
| 1 | `crossplane-packages` | Pinned `Function` (patch-and-transform) and `Provider` (S3) packages, by digest, with `provider-family-aws` pinned explicitly; `defaultActivations` limited to the S3 kinds we use |
| 2 | `crossplane-config` | `ProviderConfig` using web identity |
| 3 | `idp-apis` (next change) | The golden-path definition and composition (XRD and Composition) |
| 4 | team requests (next change) | One application per team request repository |

Argo CD gets a health check for `Application` so waves wait for each other, and a resource exclusion for
`ProviderConfigUsage`. Packages, XRDs and Crossplane's CRDs carry `argocd.argoproj.io/sync-options:
Prune=false,Delete=false`: removing one from git must never cascade into deleting every resource of its kinds.

Pinned today: Crossplane chart **2.5.0** (the newest minor; `sandbox` is where new versions are proven), `provider-aws-s3` **v2.10.0**,
`function-patch-and-transform` **v0.11.3**.

**Projects.** Two new Argo CD projects, both denying the escalation kinds listed in ADR-0021:

| Project | Source | May deploy |
|---|---|---|
| `platform-crossplane-install` | The pinned Crossplane chart only | `crossplane-system`; cluster kinds CRD, ClusterRole, ClusterRoleBinding, Namespace and webhook configurations; Secrets only in `crossplane-system` |
| `platform-crossplane-config` | `idp-gitops` | Crossplane package and configuration kinds only (Provider, Function, DeploymentRuntimeConfig reference, ProviderConfig, XRD, Composition); no CRDs, no RBAC |

A team's project (next change) may deploy only the golden-path kinds into the team's own namespace, never raw AWS
managed resources, which would skip the platform's defaults.

**AWS identity.** An IAM role in stack `30-cluster-iam`, which survives rebuilds alongside the cluster OIDC
configuration it trusts:

- Trust: exactly `system:serviceaccount:crossplane-system:<fixed name>` and the token's audience (`StringEquals`).
  The `DeploymentRuntimeConfig` fixes the service-account name; by default Crossplane adds a revision hash.
- Permissions: bucket-level S3 actions only (create, delete, read, and set encryption, public access block,
  ownership controls, versioning, tags, policy, lifecycle), only on `arn:aws:s3:::mlz-idp-<env>-*`. No object, ACL
  or IAM actions.
- A permission boundary caps the role to the same scope and denies IAM, STS and account-level S3 settings.
- The role ARN never enters git: the bootstrap renders the `DeploymentRuntimeConfig` from Terraform output (ADR-0021).
- One shared role and provider config for the MVP. When a second team joins, split into a role per team, limited to
  `mlz-idp-<env>-<team>-*`, with a provider config per team namespace.

**Names and adoption.** The golden-path composition builds every bucket name itself, as
**`mlz-idp-<env>-<team>-<request name>`** (for example `mlz-idp-sandbox-platform-reports`), and sets it as the
managed resource's external name. This replaces the example format in ADR-0019. The organisation prefix makes clashes
with other AWS customers unlikely, and putting the environment early lets IAM be scoped per environment by prefix. S3
names are at most 63 characters, so the golden-path API limits the length of the team and request names. A request can't choose a name, an external name or deletion settings, so it can't adopt a bucket it
doesn't own. The IAM prefix must never match the Terraform state bucket. Fixed names let the next day's cluster adopt
yesterday's buckets (ADR-0019); the cost is that S3 names are global, so a name taken elsewhere fails the request.

**Deleting a request.** As decided in ADR-0020, deleting a request from git deletes its bucket, with the merged pull
request as approval. Safety nets: buckets are created with `forceDestroy: false`, so S3
refuses to delete a bucket that still holds objects, and versioning is on. Renaming or moving a request file deletes
and recreates its bucket.

**Bucket defaults** in the composition: all four public-access-block settings on; object ownership
`BucketOwnerEnforced` (ACLs off); SSE-S3 encryption with a bucket key; a bucket policy denying non-TLS access;
versioning on, with a lifecycle rule expiring old (noncurrent) versions after **30 days**; tags
`idp:managed-by=crossplane`, `idp:env`, `idp:team`, `idp:request`. Account-wide S3 Block Public Access is turned on, through
Terraform, as a backstop. It affects the whole AWS account, so it was checked first (2026-12-08): no bucket in the
account had a public policy, public ACL or website, and every bucket already blocked public access itself.

**Up and down.** Git is the "up": `make gitops-up` installs Crossplane on every rebuild, with nothing
extra to run. Two new targets:

- `make crossplane-status`: read-only. Crossplane, packages and their health, every managed resource and composite
  resource with its ready state and external name.
- `make crossplane-down`: detaches Crossplane from a running cluster and keeps every AWS resource. Dry run unless
  `CONFIRM_CROSSPLANE_DOWN=yes`. In order, stopping on any failure:
    1. turn off automated sync, root application first (self-heal would undo the next steps);
    2. list every managed resource and composite resource;
    3. set every managed resource's management policies to leave out `Delete`, then read them back and refuse to go
       on if any still allow it;
    4. pause them (`crossplane.io/paused: "true"`) and remove their finalizers;
    5. delete compositions and XRDs, then provider configs, then packages;
    6. remove Crossplane itself and its applications, keeping all CRDs.
  Steps 3 and 4 must finish before step 5: deleting an XRD or a package removes its CRDs, which deletes every object
  of those kinds. A purge (ADR-0019) restores `Delete` before deleting.
- `make cluster-down` needs nothing extra: destroying the cluster deletes nothing inside it.

### Consequences

- Good: Crossplane comes back identically on every rebuild, and its upgrades are reviewed changes in `idp-gitops`.
- Good: no AWS keys exist anywhere; a stolen provider token reaches only buckets with the platform prefix.
- Good: the community packages have no pull window, so an old pin still works months later.
- Bad: the community packages are unsigned and have no SBOM; we rely on digest pins. Mirroring them to a private
  registry and verifying signatures are follow-ups.
- Bad: the install project may create and overwrite CRDs cluster-wide, limited by its single pinned source. Recorded in
  [Security exceptions](../architecture/security-exceptions.md).
- Bad: a provider package effectively holds cluster-admin plus the AWS role; only `platform-crossplane-config` may
  install packages.
- Bad: the role trusts the persistent OIDC configuration, so any other cluster built on that configuration gets the
  same trust. Keep one OIDC configuration per environment.
- Bad: more moving parts to keep pinned: chart, two provider packages, a function, and three projects.

## Pros and cons of the options

### A1: Helm chart through Argo CD

- Good: the documented install; versions pinned in git; Argo CD shows its health.
- Bad: needs Argo CD controller rights for Crossplane's kinds (ADR-0021) and OpenShift value overrides.

### A2: OperatorHub operator

- Good: OLM install like the GitOps operator.
- Bad: a distribution with its own release and support model, behind upstream; not needed for the MVP.

### A3: bootstrap script

- Good: no extra Argo CD rights.
- Bad: moves a platform component out of GitOps; drift isn't corrected.

### B1: crossplane-contrib packages

- Good: no pull window; same code base as the official packages.
- Bad: community-supported, unsigned, no SBOM.

### B2: Upbound official packages

- Good: vendor-built, signed.
- Bad: without a subscription only releases from the last 12 months can be pulled, so a rebuild pinned to an older
  version eventually fails ([Upbound policy](https://docs.upbound.io/providers/policies/)).

### C1: web identity

- Good: short-lived credentials, nothing stored; supported on ROSA clusters that use STS through the pod identity
  webhook ([ROSA docs](https://docs.openshift.com/rosa/authentication/assuming-an-aws-iam-role-for-a-service-account.html)).
- Bad: trust policy must match the exact service account and audience; one more IAM role to manage.

### C2: static keys

- Good: simplest to set up.
- Bad: long-lived secrets to store and rotate; ruled out by our security posture.

## More information

- Crossplane v2: [What's new](https://docs.crossplane.io/latest/whats-new/),
  [Managed resources](https://docs.crossplane.io/latest/managed-resources/managed-resources/),
  [Crossplane with Argo CD](https://docs.crossplane.io/latest/guides/crossplane-with-argo-cd/).
- Releases: [Crossplane](https://github.com/crossplane/crossplane/releases),
  [provider-upjet-aws](https://github.com/crossplane-contrib/provider-upjet-aws/releases).
- Answers ADR-0019's open questions: keeping a resource is a management policy without `Delete`; S3 refuses to delete
  a bucket with objects unless `forceDestroy` is set; sync is paused by turning off automated sync on the root
  application first.
- To check during implementation: `ProviderConfig` or `ClusterProviderConfig` for namespaced managed resources; the
  token audience on ROSA HCP; the exact OpenShift values for the chart and the `DeploymentRuntimeConfig`.
- Revisit: per-team roles and provider configs when a second team joins; signature verification when available.

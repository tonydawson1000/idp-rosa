# 0020 Bootstrap OpenShift GitOps with a pinned, scripted up/down layer

- **Status:** Accepted; controller rights made precise by [0021](0021-argocd-controller-rights-and-account-specific-objects.md)
- **Date:** 2026-12-07
- **Deciders:** platform engineering

## Context and problem statement

The first golden path (an S3 bucket by pull request) needs Argo CD on the cluster: it applies what is in the
`idp-gitops` repository and, through Crossplane, creates cloud resources ([ADR-0012](0012-repository-strategy.md)).
The `sandbox` cluster is rebuilt daily ([ADR-0016](0016-cluster-sizing-and-cost.md)), so getting Argo CD running
must be automated, repeatable and quick, and it must be just as easy to remove.

Something has to install Argo CD before Argo CD can manage anything. That bootstrap step holds cluster-admin
rights, and a mistake while removing it could cascade into deleting what Argo CD manages, including the AWS
resources Crossplane created ([ADR-0019](0019-keep-crossplane-resources-across-rebuilds.md)).

## Decision drivers

- Separate from the cluster's lifecycle: GitOps has its own up and down, apart from `cluster-up` / `cluster-down`
- Reproducible: every daily rebuild gets exactly the same operator version and settings
- Removing GitOps must never delete what it deployed, or the cloud resources behind it
- Least privilege: Argo CD deploys only what the platform has approved, from the repositories it has approved
- No secrets in git, on command lines or left on disk
- Demo-able soon: the MVP shouldn't need extra infrastructure

## Considered options

1. **A script in `idp-rosa` (`make gitops-up` / `gitops-down` / `gitops-status`) applying pinned manifests from `idp-gitops`**
2. Terraform (Kubernetes or Helm provider) as a new stack after `40-cluster`
3. The same script, but with Argo CD then managing its own operator and settings
4. A Red Hat managed add-on or a cluster-creation hook

## Decision outcome

Chosen option: **1**.

**Layer.** GitOps is a separate, non-Terraform layer after `40-cluster`. `idp-rosa` holds the script, credentials
handling, config (`config/<env>/gitops.yaml`) and runbooks. `idp-gitops` holds every manifest, in
`bootstrap/<cluster>/`. The script fetches that folder at a **pinned commit SHA** (never a tag or branch: tags can be
moved), checks the commit is on `main` (the git host also serves commits from forks by SHA), renders each phase and
refuses any kind the phase isn't expected to contain, then applies it with server-side apply:

| Phase | `idp-gitops` folder | What it applies |
|---|---|---|
| 1 | `bootstrap/<cluster>/operator/` | The OpenShift GitOps operator: namespace, operator group, subscription |
| 2 | `bootstrap/<cluster>/argocd/` | Settings for the default Argo CD instance, the projects and the root application |

**Operator: OpenShift GitOps, pinned, upgraded only by people.** The subscription names a channel and an exact
starting version, with **manual** install-plan approval. `gitops-up` approves only the install plan for the pinned
version; it reports, and never approves, any other. An upgrade is a reviewed change to the pin in `idp-gitops`,
tested on `sandbox` first and promoted to other environments like any other software change, then applied by a
person running `make gitops-up`. The bootstrap, not Argo CD, owns the operator and the instance settings, so
`gitops-down` can remove them without Argo CD putting them back.

**Instance and access.** The operator's default instance (`openshift-gitops`), configured so that:

- the local `admin` account is disabled, and users log in with OpenShift only;
- nobody has rights by default, and OpenShift cluster admins are Argo CD admins;
- the web UI keeps its public route for the MVP and demos (OpenShift login only).

**Projects.** The built-in `default` project, which allows anything, is emptied, and `gitops-up` checks that it
stays empty. Two projects take its place, both limited to the `idp-gitops` repository:

| Project | Used by | May deploy |
|---|---|---|
| `platform-root` | The root application | Only `Application` objects, only in `openshift-gitops` |
| `platform` | Child applications (one per component) | Only listed namespaces (today `idp-system`) and listed cluster-scoped kinds (today `Namespace`); never into `openshift-gitops`, and never Secrets, Roles, RoleBindings or Argo CD objects |

So nothing synced from git can change Argo CD's own projects, secrets or permissions. Each new component widens
`platform` deliberately, in review. Team request repositories will get their own projects, limited to their own
namespaces.

**Root application.** One root application per cluster, `<cluster>-root`, syncs `idp-gitops/clusters/<cluster>/`
on `main` (environments are folders on `main`, ADR-0012). Child applications are added there in sync-wave order
(app of apps); ApplicationSets come when a second team is onboarded. Sync is automated, with **prune and self-heal on**:
git is the source of truth, so removing a manifest or a request file from git removes it from the cluster and, through
Crossplane, deletes the resource it describes. The merged pull request is the human approval for that deletion.

**No cascading deletes.** No Application, root or child, carries a `resources-finalizer`, and ApplicationSets keep
resources when deleted. `gitops-up` refuses to finish if it finds a finalizer. Deleting an Application therefore never
deletes what it manages.

**`gitops-down` is fail-closed.** It shows what it will do and acts only with `CONFIRM_GITOPS_DOWN=yes`. It then turns
off automated sync (root application first, so self-heal can't undo the rest), removes ApplicationSets while keeping
their Applications (so nothing can re-add finalizers), removes finalizers, and checks each Application again just before
deleting it, refusing if one remains. It then deletes the projects and the Argo CD instance while the operator is still running, removes the
operator, clears any instance the operator recreated before it stopped (with no Applications left, removing that
instance's cleanup finalizer can't cascade), and deletes the namespaces. It never deletes CRDs: deleting a CRD deletes every object of that kind, and Crossplane would delete the AWS resources behind them.
What Argo CD deployed keeps running, unmanaged, until the next `gitops-up` adopts it. Deleting resources stays an
explicit purge (ADR-0019).

**Credentials.** The script logs in as the htpasswd `cluster-admin` ([ADR-0008](0008-htpasswd-now-oidc-later.md)). It
reads the password from AWS Secrets Manager into a variable, exchanges it for an OAuth token through `curl` with its
options on stdin, writes the token to a private temporary kubeconfig, and on exit logs out (revoking the token) and
deletes it. It refuses to act on any cluster other than the one `config/<env>/cluster.yaml` names. `make cluster-login` uses the same
login for people, writing the token to a private per-cluster kubeconfig instead of putting the password on `oc login`.

### Consequences

- Good: `make cluster-up` then `make gitops-up` rebuilds the platform from git; `make gitops-down` rehearses the
  removal without a cluster rebuild.
- Good: every rebuild runs the same operator version; upgrades are deliberate and tested.
- Good: removing GitOps, or a whole cluster, never deletes data or cloud resources.
- Bad: a merge to `idp-gitops` `main` is effectively cluster-admin on every cluster that tracks it. The git host
  account is the root of trust: keep `main` protection applied, without bypass, and use MFA on the account.
- Bad: today `main` requires no approving review, because there is one maintainer. The person merging is the only
  human approval, including for deletions. Revisit before a second person or team contributes: require code-owner
  review on the request repositories, and protect production resources with Crossplane management policies (ADR-0019).
- Bad: because no Application has a finalizer, removing an Application leaves its resources running unmanaged. To
  retire a component, remove its manifests first (pruning deletes them), merge, then remove its Application.
- Bad: the bootstrap uses a shared admin login and a public Argo CD route. Both are recorded in
  [Security exceptions](../architecture/security-exceptions.md) until SSO replaces htpasswd (ADR-0008).
- Bad: the default instance's controller has broad cluster rights; the projects are what limit it.
- Bad: the `platform` project may create or adopt any `Namespace`. Keep its namespace list short and reviewed.

## Pros and cons of the options

### Option 1: script in `idp-rosa`, pinned manifests in `idp-gitops`

- Good: Kubernetes objects stay out of Terraform; the manifests stay in the repository Argo CD reads.
- Good: the script handles waiting and the install-plan approval that a plain apply can't.
- Bad: a script to maintain, and two repositories to change for an upgrade (the manifest, then the pin).

### Option 2: Terraform stack

- Good: one tool and one state for everything.
- Bad: Terraform can't plan objects whose CRDs don't exist yet, so it needs two stacks or workarounds.
- Bad: Terraform state would track objects Argo CD then changes.

### Option 3: Argo CD manages its own operator and settings

- Good: after the first install, everything is reconciled from git.
- Bad: self-heal fights `gitops-down`, and a bad change to Argo CD's own settings can lock it out of fixing itself.
  Revisit once the platform has a second cluster to manage it from.

### Option 4: managed add-on or creation hook

- Good: nothing to run by hand.
- Bad: ties GitOps to the cluster's lifecycle, which is what the separate up/down is meant to avoid, and gives less
  control over the version.

## More information

- Runbooks: [GitOps up](../runbooks/gitops-up.md), [GitOps down](../runbooks/gitops-down.md).
- Pinned today: channel `gitops-1.22`, version `openshift-gitops-operator.v1.22.5`, the first release whose notes list
  OpenShift 4.22 ([GitOps 1.22 release notes](https://docs.redhat.com/en/documentation/red_hat_openshift_gitops/1.22/html/release_notes/gitops-release-notes)).
- Revisit: a dedicated Argo CD instance when the `platform` cluster deploys to `workloads`, or when tenants need their
  own scope; a private route or no route when the platform holds anything sensitive; signature verification of
  `idp-gitops` commits (squash merges are signed by the git host's key, so verification would prove only "merged
  through the host").

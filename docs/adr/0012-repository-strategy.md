# 0012 Split the IDP into repositories by lifecycle and owner, starting with three

- **Status:** Accepted
- **Date:** 2026-12-07 (proposed 2026-11-30)
- **Deciders:** platform engineering

## Context and problem statement

The first golden path is "request an S3 bucket by pull request": a team commits a request, Argo CD (OpenShift
GitOps) applies it to a cluster and Crossplane creates the bucket in AWS. That needs more than the Terraform in
this repo: what each cluster runs (Argo CD bootstrap and root applications), the platform components (Crossplane,
its providers, policy), the golden-path APIs (Crossplane XRDs and Compositions) and the teams' requests.

These parts change at different rates, have different owners and reviewers, and have different blast radii. The
question is how to spread them across repositories, how to name them, and how to start without slowing the MVP.

This ADR was first proposed on 2026-11-30 with a narrower question (where shared Terraform modules and Claude Code
configuration should live) and deferred. That part is still open; see [More information](#more-information).

## Decision drivers

- Separate by lifecycle and blast radius: Terraform state, in-cluster config, golden-path APIs and team requests
  change at different rates
- A team's requests need their own owners and review rules, separate from the platform team's code
- Don't create more repositories than the MVP can keep tidy (each one needs protection, hooks and CI)
- Make a later split mechanical: folder boundaries now become repository boundaries later
- Find every IDP repository at a glance on the git host
- Everything as code, so the platform can be destroyed and rebuilt from the repositories alone

## Considered options

1. **Target split by lifecycle, started with three repositories** (`idp-rosa`, `idp-gitops` with services and APIs
   as folders, and one request repository per team)
2. The full target split now: five or more repositories
3. One platform monorepo with a folder per concern
4. Keep everything in `idp-rosa`

## Decision outcome

Chosen option: **1**.

**Target layout.** Every IDP repository name starts with `idp-`:

| Repository | Holds | Owner |
|---|---|---|
| `idp-rosa` (exists) | Terraform for AWS and the ROSA clusters, docs, ADRs | Platform team |
| `idp-gitops` | What each cluster runs: `bootstrap/<cluster>/`, `clusters/<cluster>/` (root app, ApplicationSets), `tenants/<team>.yaml` (onboarding a team is one file) | Platform team |
| `idp-services` | Platform components: Crossplane, its providers, policy engine; per-cluster overlays, versions pinned per environment | Platform team |
| `idp-apis` | Golden paths as versioned APIs, e.g. `storage/bucket/` (XRD, Composition, policy, examples, tests) | Platform team |
| `idp-team-<name>-requests` | What a team asks for (its requests); registered through `idp-gitops/tenants/` | That team, platform team reviews |

**Starting point (now).** Three repositories, all public:

- `idp-rosa`, as today.
- `idp-gitops`, with `services/` and `apis/` as top-level folders that become `idp-services` and `idp-apis` later.
- `idp-team-platform-requests`: the platform team's own requests, as customer zero for the first golden path.

Environments are folders on `main`, not long-lived branches. Each repository follows the same Git workflow as this
one ([ADR-0018](0018-git-host-neutral-workflow.md)): protected `main`, signed Conventional Commits, squash merge,
pre-commit hooks and a changelog.

### Consequences

- Good: the developer-facing boundary (team requests) is real from the first day, with its own owners.
- Good: three repositories to set up and keep tidy during the MVP, not five.
- Good: public repositories need no read credentials in Argo CD, which removes a bootstrap step.
- Bad: moving `services/` and `apis/` out of `idp-gitops` later changes the paths Argo CD watches. That's a
  planned, mechanical change, made when they need their own release cadence or owners.
- Bad: public repositories mean nothing private may ever be committed: no account ids, emails, credentials or
  internal hostnames. This already applies to `idp-rosa`.
- Bad: the workflow tooling (hooks, changelog, Claude Code skills) is copied into each new repository until a
  shared home exists.

## Pros and cons of the options

### Option 1: target split, started with three

- Good: the boundaries that matter early (Terraform, cluster config, team requests) are separate now.
- Good: low setup cost during the MVP; the later split is planned.
- Bad: a later move of two folders.

### Option 2: full split now

- Good: final shape from the start, no later move.
- Bad: five repositories to protect, hook and keep in step before the first bucket exists.
- Bad: versioned APIs in their own repository add release work the MVP doesn't need yet.

### Option 3: one monorepo

- Good: one place, one set of tooling.
- Bad: team requests share owners and review rules with platform code.
- Bad: one blast radius; Terraform state and in-cluster config change at very different rates.

### Option 4: everything in `idp-rosa`

- Good: no new repositories.
- Bad: mixes the Terraform deployment repository with in-cluster config and team requests; the same drawbacks as
  option 3, plus a confusing name.

## More information

- Still open from the original proposal: whether shared Terraform modules and the Claude Code configuration
  (skills, agents, conventions) move into a shared plugin or module repository. Until then, new repositories copy
  what they need from `idp-rosa`. Revisit when the copies start to diverge, or when a project outside the IDP
  needs them.
- Revisit the starting point when `services/` or `apis/` need their own release cadence or owners, or when a
  second team is onboarded.
- Related: [ADR-0019](0019-keep-crossplane-resources-across-rebuilds.md) (what happens to resources the requests
  create when a cluster is rebuilt).

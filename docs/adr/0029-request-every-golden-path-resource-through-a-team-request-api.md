# 0029 Request every golden-path resource through a team request API

- **Status:** Accepted
- **Date:** 2026-12-16
- **Deciders:** platform engineering

## Context and problem statement

The platform offers two kinds of cloud resource today. VMs are **team requests**: a short golden-path API
([ADR-0026](0026-aws-virtual-machines-through-a-crossplane-golden-path.md),
[ADR-0027](0027-azure-virtual-machines-through-a-crossplane-golden-path.md)) that a template turns into cloud
resources, with the names, tags and guardrails set by the platform. Buckets and resource groups are not. They are
written as raw Crossplane managed resources ([ADR-0022](0022-crossplane-install-provider-and-aws-identity.md),
[ADR-0025](0025-azure-resource-groups-through-crossplane-with-workload-identity.md)), and whoever writes them copies
every setting and tag by hand: seven objects for one bucket.

The platform's offerings will be pick-list items in a catalogue (Backstage later). Every request must be tied back to
an internal team, so that FinOps can report which team has which resources and what each one costs. A copied tag
with a typo, or a missing one, breaks that report without anyone noticing. Which route should every resource take?

## Decision drivers

- One shape for every offering, so a catalogue entry is a small form, whatever it builds
- Every resource carries the same cost and ownership tags (ADR-0024), set by the platform, never by hand
- Security defaults are guaranteed, not reviewed in: a team can't leave out or weaken one
- Names follow one rule, so a rebuilt cluster adopts what an earlier one made (ADR-0019)
- Ready for per-team cost reporting later, without re-tagging what exists

## Considered options

1. **A team request API for every offering.** One golden-path API per resource kind; raw managed resources only in
   platform tests.
2. **Raw managed resources, checked by policy.** Keep writing raw resources and add admission policies that refuse
   any without the right tags and settings.
3. **Raw managed resources written by catalogue templates.** Backstage templates generate the raw objects with the
   tags filled in.

## Decision outcome

Chosen option: **1, a team request API for every offering**, because it is the only option where the platform, not
the requester, sets the tags and defaults on every path: git, a catalogue, or a team's own repository.

- **Every offering is an API.** A team request names the resource and its team and picks from a few options; the
  template builds everything else. Raw managed resources are for platform tests only (`clusters/<cluster>/smoke-test/`
  in idp-gitops). Argo CD may create only the platform's API kinds in a request namespace, listed by name, never raw
  managed resources.
- **The first two new APIs** are `AWSBucket` (group `storage.idp.internal`), which builds a bucket with every default
  from ADR-0022, and `AzureResourceGroup` (group `resources.idp.internal`), which builds an empty resource group.
  VMs stay in `compute.idp.internal`. Each API is its own change, and a new resource kind gets its API before its
  first request.
- **Every request carries the same tags,** set by the template: `project`, `owner`, `cost-center`, `managed-by`,
  `env` and `ttl` (ADR-0024), and `idp:managed-by`, `idp:env`, `idp:cluster`, `idp:team` and `idp:request`
  (`<namespace>.<name>`). `idp:team` is the key for cost per team.
- **Names follow config.** A bucket or resource group is named `<prefix>-<team>-<request>`, with the prefixes from
  `config/<env>/crossplane.yaml` and `config/<env>/azure.yaml`. `make gitops-up` hands them to the templates in the
  `idp-platform` EnvironmentConfig. A name fixed by the request means a rebuilt cluster adopts the resource without a
  lookup (unlike a VM, ADR-0028).
- **The team, for now,** is the request's `team` field, checked only against a naming pattern. For the MVP every
  request comes from the platform team (`team: platform`).

### Consequences

- Good: the catalogue offers small forms, and every resource can be traced to a team from its tags.
- Good: a guardrail fixed in a template reaches every new request of that kind.
- Bad: each new resource kind costs an API (definition, template, Argo CD's rights) before its first request.
- Bad: Argo CD's rights live in the bootstrap, so a new API reaches a cluster only through a reviewed bump of the
  pinned idp-gitops commit in `config/<env>/gitops.yaml` and a `make gitops-up`.
- Bad, for now: `team` is free text. A request can name any team, and nothing checks it is a real one.

## Pros and cons of the options

### Option 1: a team request API for every offering

- Good: tags, names and defaults come from one template per kind, whoever or whatever writes the request.
- Good: the same request works from git today and from a catalogue form later.
- Bad: more to build per kind than a raw resource.

### Option 2: raw managed resources checked by policy

- Good: nothing to build per kind beyond its policy.
- Bad: the requester still writes every setting; the policy only refuses mistakes, it doesn't fix them.
- Bad: one policy per kind and setting, drifting from what the templates would have said.

### Option 3: raw managed resources written by catalogue templates

- Good: easy for the person using the catalogue.
- Bad: anything that skips the catalogue (a pull request by hand) skips the guardrails.
- Bad: changing a default means changing every generated file already in git.

## More information

Follow-ups, not decided here:

- **Where the team comes from.** Derive `idp:team` from where the request lives, such as the team's own namespace
  and its `idp-team-<name>-requests` repository (ADR-0012), and check it against a list of real teams, so a request
  can't name another team.
- **Cost per team.** AWS shows a tag in Cost Explorer only once it is activated as a cost allocation tag in the
  billing console (`idp:team`, `idp:request`); Azure cost analysis reads tags as they are. A FinOps reporting ADR
  will cover both.
- **The raw test resources.** The `smoke-test`, `demo-01` and `wednesday-01` bucket and resource group stay as
  platform tests. Moving one under an API needs care: deleting a raw resource with `managementPolicies: ["*"]`
  deletes it in the cloud.

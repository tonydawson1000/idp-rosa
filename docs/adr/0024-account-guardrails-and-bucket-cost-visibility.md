# 0024 Keep account guardrails in stack 10, and make Crossplane buckets visible on cost

- **Status:** Accepted
- **Date:** 2026-12-08
- **Deciders:** platform engineering

## Context and problem statement

Crossplane ([ADR-0022](0022-crossplane-install-provider-and-aws-identity.md)) lets a merged pull request create S3
buckets, and those buckets survive every cluster rebuild ([ADR-0019](0019-keep-crossplane-resources-across-rebuilds.md)).
Two risks follow: a bucket shared outside the account by mistake, and buckets nobody remembers, which the account
budget won't notice because each is cheap. ADR-0022 already decided on account-wide S3 Block Public Access; this
ADR decides where the account guardrails live, adds one, and decides how bucket cost stays visible.

## Decision drivers

- Account-wide settings are code, reviewed, and applied only on explicit instruction (foundation layer)
- Detect sharing that Block Public Access doesn't stop (another AWS account, not "public")
- Spot forgotten buckets without ever deleting anything automatically
- No billing permissions in the platform's automation; nothing that costs money to run

## Considered options

| Question | Chosen | Rejected |
|---|---|---|
| Where account guardrails live | Stack `10-account-roles`, next to the budget | A new account-guardrails stack |
| IAM Access Analyzer | External-access analyzer (free) | Unused-access analyzer (paid); none |
| Cost-allocation tags | Activated by hand, once, documented | Activated by Terraform |
| Forgotten buckets | An expiry tag that `make cost-check` warns about | The bucket's age alone |

## Decision outcome

- **Stack 10 holds the account guardrails.** It is account-scoped, persistent, applied only on instruction, and
  already holds the budget. `config/account.yaml → guardrails` turns each on: S3 Block Public Access (all four
  settings) and IAM Access Analyzer. Both affect the whole account, including the pre-existing ROSA setup, so a
  change is checked first (2026-12-08: no bucket in the account was public; all four, including the clusters' image
  registry buckets, blocked public access themselves). To roll back, set the switch to `false` and apply stack 10. The setting belongs to the account: `false`, or
  destroying stack 10, removes it, whoever set it.
- **IAM Access Analyzer, external-access type, in the account region.** Free. It reports any bucket, role or key
  shared with another AWS account or publicly, for resources in `region` (roles are global; other regions'
  buckets and keys are not covered, and the project uses one region). Findings on the pre-existing ROSA setup or `ManagedOpenShift*`
  resources are reported, never acted on (ADR-0007). Findings are read in the console or with the CLI; alerts are a
  follow-up. Expected from day one: the `idp-HCP-ROSA-*` and `ManagedOpenShift*` roles trust Red Hat's AWS account by
  design (an archive rule for them can follow).
- **Cost-allocation tags are activated by hand, once.** A tag only appears in Cost Explorer after someone activates
  it in the Billing console, only from then on, and only after AWS has seen it on a resource (allow up to a day).
  Keys to activate: `project`, `env`, `owner`, `cost-center`, `managed-by`, `ttl`, `stack`, `cluster`, `idp:team`,
  `idp:request` (the `idp:` keys once the first bucket exists). The cost-check runbook carries the same list.
  `cost-center` is still a placeholder in `config/account.yaml` until finance provides a code. Terraform would need
  Cost Explorer permissions, and fails until each key exists.
- **Crossplane buckets carry an expiry tag.** Every bucket gets `ttl`, the tag our stacks already use (`daily`,
  `persistent`), with a third form: a date, `YYYY-MM-DD` in UTC. The golden-path composition sets it to 30 days after
  the request is created unless the request asks for a later date or `persistent`; both are visible in the request's
  pull request, which is where they are reviewed. `make cost-check` will list every Crossplane bucket with its age,
  size, object count and `ttl`, and warn about any bucket past its date, with an unreadable `ttl`, or missing
  `idp:team`/`idp:request` (built with the Crossplane scripts; the smoke-test bucket sets its date by hand). It never
  deletes: a bucket is deleted by removing its request from git. Dates make `ttl` noisy as a Cost Explorer grouping;
  group by `idp:team` instead.
- **The budget is a backstop, not the bucket control.** It is account-wide and includes the pre-existing ROSA setup,
  so a few small buckets won't move it; the per-bucket listing and, once activated, per-team cost views are the
  control.

Crossplane buckets also carry the full mandatory tag set (`project`, `owner`, `cost-center`, `managed-by`, `env`,
`ttl`) plus `idp:team` and `idp:request`, set by the composition (the smoke test sets them by hand), so they can be
filtered like everything else. Account-scoped resources in stack 10 use `env = account` and `ttl = persistent`.
Bucket names (`<bucket_prefix>-<team>-<request>`) must fit S3's 63 characters: the golden-path API limits the team
and request lengths.

### Consequences

- Good: account guardrails sit in one reviewed place, with one switch each.
- Good: sharing with another account is detected, at no cost.
- Good: forgotten buckets surface on their own, and nothing is ever deleted by a timer.
- Bad: stack 10's name ("account roles") is now narrower than what it holds; its docs say "account-wide settings".
- Bad: Access Analyzer findings and expiry warnings need someone to read them until alerts exist.
- Bad: cost-allocation tags depend on a manual step; until it is done, per-team cost views are empty.
- Bad: a long-lived bucket needs its request updated (later date or `persistent`).

## Pros and cons of the options

### Stack 10 versus a new account-guardrails stack

- Stack 10: no new state, Makefile scope or runbook; already account-scoped and persistent.
- New stack: a cleaner name; more to build and run for two resources.

### Access Analyzer types

- External access: free; covers the risk Block Public Access leaves open.
- Unused access: finds unused roles and permissions, but is charged per role analysed.
- None: no detection of cross-account sharing.

### Cost-allocation tags

- By hand: no billing permissions anywhere; a two-minute, one-time step.
- Terraform: as code, but needs Cost Explorer rights and fails until the keys exist.

### Expiry tag versus age only

- Expiry tag: a nudge with an owner's intent ("keep until"), warn-only.
- Age only: simpler, but a 90-day-old bucket may be intended or forgotten; nobody can tell.

## More information

- [S3 Block Public Access](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html),
  [IAM Access Analyzer](https://docs.aws.amazon.com/IAM/latest/UserGuide/what-is-access-analyzer.html),
  [Activating cost allocation tags](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/activating-tags.html).
- Revisit (platform engineering): Access Analyzer alerts (EventBridge) and a scheduled cost-check, when a second team
  joins the platform.

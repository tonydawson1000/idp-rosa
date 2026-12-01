# 0014 Git workflow: Conventional Commits, squash merge, signed commits

- **Status:** Superseded by [ADR-0018](0018-git-host-neutral-workflow.md)
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

This is the first of many IDP repositories, and we want strict, consistent Git practice across all of them:
readable history, explicit breaking changes, a changelog, and a `main` branch that only changes through review.
The repository is public on GitHub.

## Decision drivers

- One convention across every IDP repo; consistent output from humans and AI assistants
- Enforcement that can't be skipped (`--no-verify` defeats local hooks)
- Infrastructure history must answer "what changed X, and when?"
- Low ceremony for a small team

## Considered options

1. **Conventional Commits, enforced on the PR title, squash merge only, signed commits, generated changelog**
2. Conventional Commits enforced only by a local hook
3. No convention, free-form messages

## Decision outcome

Chosen option: **1**.

| Element | Implementation |
|---|---|
| Format | [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/): `type(scope)!: subject` |
| Types | `feat fix perf refactor docs test build ci chore revert` |
| Scopes (required) | `bootstrap account-roles network cluster-iam cluster config scripts docs adr claude repo ci deps changelog` |
| Breaking (`!` / `BREAKING CHANGE:`) | Destroys or replaces a persistent resource, changes the config schema incompatibly, or changes state keys |
| Local feedback | `conventional-pre-commit` at the `commit-msg` stage (`make hooks`) |
| Enforcement | PR title check (`.github/workflows/pr-checks.yml`) + `main` ruleset requiring it |
| Merge | **Squash only.** The PR title becomes the single commit on `main`, so branch WIP commits don't matter |
| Signing | SSH-signed commits; ruleset requires signatures on `main` (GitHub signs UI squash merges) |
| `main` ruleset | PR required, linear history, no force-push or deletion, required checks, no bypass (`.github/rulesets/main.json`, applied by `make github-settings APPLY=1`) |
| Changelog | **Changelog only, no versions or tags.** `git-cliff` generates `CHANGELOG.md` grouped by month; each PR updates it (`make changelog`), and the `Changelog` check verifies it |

The type and scope lists live in three places: `.pre-commit-config.yaml`, `.github/workflows/pr-checks.yml` and
`docs/contributing.md`. Change all three together.

### Consequences

- Good: a clean, searchable, uniformly formatted `main`; breaking infrastructure changes are flagged in history and the changelog.
- Good: rules are enforced server-side, and the settings themselves are code.
- Good: the same files can be copied to every IDP repo (scopes change per repo).
- Bad: some ceremony, plus a changelog commit in every PR. Two PRs open at once means the second one has to regenerate after rebasing.
- Bad: with zero required approvals, a solo maintainer can merge their own PRs. Raise `required_approving_review_count`
  and `require_code_owner_review` once there is a second maintainer.
- Neutral: no semantic versions for this deployment repo. Shared module or plugin repos (ADR-0012) should add release-please for versions.

## More information

Revisit when a second maintainer joins (review requirements) or when this repo is consumed by others (versioning).

# 0018 Keep the Git workflow independent of the git host

- **Status:** Accepted
- **Date:** 2026-12-01
- **Deciders:** platform engineering
- **Supersedes:** [ADR-0014](0014-git-workflow-conventional-commits.md)

## Context and problem statement

[ADR-0014](0014-git-workflow-conventional-commits.md) set our Git workflow and described it in terms of one git
host's features. The hosting will change: the repository starts on a hosted service and is likely to move to an
on-premises Azure DevOps Server git repository. Docs, skills and agents that name a host's features or CLI would
all need rewriting at the move, and would mislead anyone working against the new host before then.

The repository may also be visible to more people than the platform team, wherever it's hosted.

## Decision drivers

- The workflow (what we require) shouldn't change when the hosting does
- One place to change when the host changes
- Docs must work for engineers on macOS, Linux and Windows (WSL2) ([ADR-0013](0013-workstation-platform-support.md))

## Considered options

1. **Host-neutral workflow; host-specific automation isolated in a small, named set of files**
2. Keep ADR-0014 as written and rewrite everything at migration time
3. Avoid host features entirely (local hooks only)

## Decision outcome

Chosen option: **1**.

The workflow itself is unchanged from ADR-0014. It's now stated without reference to a host:

| Element | Requirement |
|---|---|
| Format | [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/): `type(scope)!: subject` |
| Types | `feat fix perf refactor docs test build ci chore revert` |
| Scopes (required) | `bootstrap account-roles network cluster-iam cluster config scripts docs adr claude repo ci deps changelog` |
| Breaking (`!` / `BREAKING CHANGE:`) | Destroys or replaces a persistent resource, changes the config schema incompatibly, or changes state keys |
| Local feedback | `conventional-pre-commit` at the `commit-msg` stage (`make hooks`) |
| Enforcement | A required pull-request check validates the PR title; `main` accepts changes only through pull requests |
| Merge | **Squash only.** The PR title becomes the single commit on `main` |
| Signing | SSH-signed commits from every workstation |
| `main` protection | PR required, linear history, no force-push or deletion, required checks, no bypass |
| Changelog | **Changelog only, no versions or tags.** `git-cliff` generates `CHANGELOG.md` by month; each PR updates it (`make changelog`) and a required check verifies it |
| Secrets | Treat the repository as readable by anyone: no secrets, personal emails or account ids, wherever it's hosted |

Docs, skills, agents and `CLAUDE.md` refer only to "the git host" or "the git repository".

### Git host adapter

Only these files may contain host-specific configuration or commands. Changing host means replacing these and
nothing else:

| File | Job |
|---|---|
| `.github/` (workflows, PR template, `rulesets/main.json`) | PR title and changelog checks, PR template, `main` protection settings for the current host |
| `scripts/git-host-settings.sh` (`make git-host-settings`) | Shows or applies merge settings and `main` protection on the current host |
| `cliff.toml` (`commit_preprocessors`) | Strips the host's suffix or prefix from squash-merge commit titles |

The host's CLI and how to register a signing key with it are covered in
[Workstation setup](../getting-started/workstation-setup.md#git-host-cli-and-signing-key), the only doc page that names a host.

Links to upstream projects that publish their source on a public code-hosting site (pre-commit hooks, tflint
plugins, tool downloads, Red Hat documentation sources) aren't references to *our* git host and are kept.

### Migration to Azure DevOps Server: what to check

These are expected differences, **not yet verified** against the target server version:

- PR title and changelog checks become build-validation pipelines in a branch policy.
- Squash-only and "PR required" are branch policies on `main`.
- Azure DevOps may not verify or display commit signatures, so "signed commits" would rely on local hooks and review
  instead of server enforcement.
- The default squash-merge message may prefix the title (for example `Merged PR 123: ...`); `cliff.toml` must strip it,
  or the changelog check will fail.

### Consequences

- Good: a host move touches a known, short list of files.
- Good: docs read correctly before and after the move.
- Bad: the adapter files and this ADR still name the current host. That's deliberate, so the integration can be found.
- Neutral: the secrets rule no longer depends on the repository being public.

## More information

Revisit when the Azure DevOps Server migration is scheduled: verify the list above and update the adapter files.

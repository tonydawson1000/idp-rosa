# Contributing

How changes get to `main`. The rationale is in [ADR-0018](adr/0018-git-host-neutral-workflow.md). The workflow is
the same whichever git host holds the repository, and works from macOS, Linux and Windows (WSL2).

## One-time setup

1. Tools: [Workstation setup](getting-started/workstation-setup.md), including **git-cliff**, your git host's CLI
   (optional) and **signed commits**.
2. In the repo: `make hooks`. This installs the `pre-commit` and `commit-msg` hooks.

## The flow

```bash
git switch -c feat/cluster-autoscaling                      # <type>/<short-desc>
# ...change, commit as often as you like (each commit message is checked)...
git commit -m "feat(cluster): add autoscaling to default pool"

make fmt validate lint                                       # same gates as the hooks, all files
make changelog TITLE="feat(cluster): add autoscaling to the default machine pool"
git commit -am "chore(changelog): update"                    # changelog commits are excluded from the changelog
git push -u origin HEAD
# Open a pull request on the git host (web UI or its CLI), titled exactly as TITLE above.
```

After the PR checks pass, **squash merge** on the git host. The PR title becomes the one commit on `main`, and the
branch is deleted. If you edit the PR title later, run `make changelog TITLE="<new title>"` again and push.

## Commit and PR title format

```text
<type>(<scope>)[!]: <lowercase imperative subject>

[optional body: why]

[optional footers]
BREAKING CHANGE: <what people must do>
Refs: #123
```

### Types

| Type | Use for |
|---|---|
| `feat` | New capability: a stack, config option, Makefile target, skill or agent |
| `fix` | Corrects wrong behaviour |
| `perf` | Faster or cheaper without changing behaviour (for example a smaller default) |
| `refactor` | Restructure with no behaviour change (plan shows no changes) |
| `docs` | Documentation only |
| `test` | Tests and checks only |
| `build` | Tooling and build: pre-commit hooks, lock files, tool pins |
| `ci` | Pull-request checks on the git host |
| `chore` | Maintenance that fits nowhere else |
| `revert` | Reverting an earlier commit |

### Scopes (required)

| Scope | Area |
|---|---|
| `bootstrap`, `account-roles`, `network`, `cluster-iam`, `cluster` | The matching `stacks/NN-*` |
| `config` | `config/` YAML and schemas |
| `scripts` | `scripts/`, `Makefile` |
| `docs`, `adr` | Documentation, decision records |
| `claude` | `CLAUDE.md` files, `.claude/` skills, agents, settings |
| `repo` | Repository-wide files: `.gitignore`, `.gitattributes`, pre-commit config, README |
| `ci` | Git host adapter files ([ADR-0018](adr/0018-git-host-neutral-workflow.md#git-host-adapter)) |
| `deps` | Provider, module and tool version bumps |
| `changelog` | Changelog regeneration (excluded from the changelog itself) |

Adding a type or scope means updating `.pre-commit-config.yaml`, the PR title check (a git host adapter file) and this page together.

### Breaking changes

Add `!` after the scope (and optionally a `BREAKING CHANGE:` footer) when someone must act. In this repo that means
the change:

- destroys or replaces a **persistent** resource (anything in a stack below the 500 band, ADR-0030), or
- changes the config schema incompatibly, or
- changes state keys or the stack layout.

### Examples

```text
feat(cluster): add autoscaling to the default machine pool
fix(network)!: move public subnets to /22
docs(adr): record CI/CD platform decision
build(deps): bump rhcs provider to 1.7.15
chore(claude): tighten terraform-engineer permissions
```

## What `main` enforces

The settings are code, kept in the git host adapter files ([ADR-0018](adr/0018-git-host-neutral-workflow.md#git-host-adapter)) and applied with `make git-host-settings APPLY=1`.

| Rule | Effect |
|---|---|
| Pull request required, squash merge only | No direct pushes; one commit per PR |
| Required checks: **PR title**, **Changelog** | Conventional title, and `CHANGELOG.md` already includes it |
| Signed commits | Unsigned commits are rejected on `main`, where the git host can verify signatures ([ADR-0018](adr/0018-git-host-neutral-workflow.md)) |
| Linear history, no force push, no deletion | History can't be rewritten |
| No bypass | Applies to admins too |

## Never

- `git commit --no-verify`, `--no-gpg-sign`, or force-pushing a shared branch
- Editing `CHANGELOG.md` by hand
- Committing secrets, state files or account ids (gitleaks and `.gitignore` back this up)

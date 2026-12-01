# Documentation conventions (docs/)

- MkDocs + `techdocs-core`, built with `make docs` in **strict** mode. Every new page must be added to
  `nav` in `mkdocs.yml`, or the build fails.
- Audience: an engineer new to this repo. Lead with what the page is for and when to use it, then steps.
- Plain, direct prose. Tables for comparisons and reference. Fenced code blocks with a language (`bash`, `hcl`, `yaml`).
- Never include account ids, secrets, personal emails or real credentials. Use placeholders like `<profile>`.
- Don't record prices or dates that go stale. Link to the source instead.
- Link to ADRs for the *why* instead of repeating rationale.
- **Every OS:** instructions must work on macOS, Linux and Windows (WSL2) ([ADR-0013](adr/0013-workstation-platform-support.md)).
  Commands are bash; where a step differs per platform, give all three. No macOS-only or GNU-only flags.
- **No git provider names:** say "the git host" or "the git repo" ([ADR-0018](adr/0018-git-host-neutral-workflow.md)).
  The one exception is the "Git host CLI and signing key" section of `getting-started/workstation-setup.md`.
  Links to upstream projects' source or release pages are fine.

## ADRs (`docs/adr/`)

- MADR format from `0000-template.md`, numbered sequentially, filename `NNNN-kebab-title.md`.
- Add the ADR to `docs/adr/index.md` and to `nav` in `mkdocs.yml`.
- Accepted ADRs are immutable: write a new one and mark the old one `Superseded by`.
- Use the `new-adr` skill.

## Runbooks (`docs/runbooks/`)

Structure: **When / Stack(s)** → **Steps** (numbered, copy-pasteable) → **Verify** → **If it fails** (symptom/cause/action table).
Every destructive step says what is lost.

## Generated

`docs/reference/*.md` come from `terraform-docs` via `make docs`. Don't edit them by hand.

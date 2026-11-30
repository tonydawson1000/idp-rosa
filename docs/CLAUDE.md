# Documentation conventions (docs/)

- MkDocs + `techdocs-core`, built with `make docs` in **strict** mode. Every new page must be added to
  `nav` in `mkdocs.yml`, or the build fails.
- Audience: an engineer new to this repo. Lead with what the page is for and when to use it, then steps.
- Plain, direct prose. Tables for comparisons and reference. Fenced code blocks with a language (`bash`, `hcl`, `yaml`).
- Never include account ids, secrets, personal emails or real credentials. Use placeholders like `<profile>`.
- Don't record prices or dates that go stale. Link to the source instead.
- Link to ADRs for the *why* instead of repeating rationale.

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

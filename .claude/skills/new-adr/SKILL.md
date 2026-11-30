---
name: new-adr
description: Create a new Architecture Decision Record in MADR format with the next number, and register it in the ADR index and mkdocs nav. Use when a significant decision is made or proposed (new tool/provider, layout, security posture, cost), or when the user asks to record/supersede a decision.
---

# New ADR

1. Find the next number: highest `docs/adr/NNNN-*.md` + 1, zero-padded to 4.
2. Copy `docs/adr/0000-template.md` to `docs/adr/NNNN-kebab-title.md`. The title is imperative ("Use X for Y").
3. Fill in each section from the conversation. Status is `Proposed` unless the user says it's decided; date is today.
   Include real considered options with honest pros and cons. Don't pad. If the context is thin, ask the user rather than invent drivers.
4. If it supersedes an ADR, add a new ADR and set the old one's status to `Superseded by [NNNN](...)`. Don't otherwise edit accepted ADRs.
5. Add a row to `docs/adr/index.md` and an entry under `Decisions (ADRs)` in `mkdocs.yml`.
6. If the decision changes conventions, update `CLAUDE.md` / `stacks/CLAUDE.md` / `docs/CLAUDE.md` to match.
7. Run `make docs` if mkdocs is installed; otherwise check the nav path by eye.

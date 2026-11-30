# 0012 Repository strategy for IDP projects

- **Status:** Proposed
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

This is the first of many platform engineering / IDP projects. Where should shared things live:
reusable Terraform modules, and Claude Code configuration (CLAUDE.md conventions, skills, persona agents)?

## Considered options

1. Repo per project, plus a shared repo for modules and a Claude Code plugin (skills + agents)
2. A single platform monorepo
3. Decide later; keep `idp-rosa` self-contained

## Decision outcome

For now, **option 3**: everything lives in this repo. The Claude skills and agents in `.claude/` are written
to be project-agnostic where possible, so they can be lifted into a shared plugin once this ADR is decided.
Revisit when the second project starts.

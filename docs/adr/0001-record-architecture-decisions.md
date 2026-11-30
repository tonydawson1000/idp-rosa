# 0001 Record architecture decisions

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

This is the first of several platform engineering / IDP projects. Decisions made now (tooling, layout,
conventions) will be copied into later projects, so the *why* needs to survive beyond chat history and memory.

## Decision outcome

Record every significant decision as a numbered MADR file in `docs/adr/`. An ADR is required when a
change adds a tool or provider, changes the layer/state layout, changes security posture, or changes
cost characteristics. Accepted ADRs are immutable: supersede them, don't edit them.

### Consequences

- Good: reviewers and future projects (and AI assistants) get context without re-deriving it.
- Bad: small overhead per decision. The `new-adr` Claude skill keeps it cheap.

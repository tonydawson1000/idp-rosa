<!-- markdownlint-disable MD041 -- PR template; the git host supplies the title -->
<!--
PR title = the squash-merge commit on main. It must be a Conventional Commit, e.g.
  feat(cluster): add autoscaling to the default machine pool
  fix(network)!: move public subnets to /22
See docs/contributing.md for types and scopes.
-->

## What and why

<!-- One or two sentences. Link issues with "Refs: #123". -->

## Plan output

<!-- For stack changes: summary of `make plan STACK=...` (adds / changes / destroys). Never paste secrets. -->

## Checklist

- [ ] PR title is a Conventional Commit; `!` added if consumers must act (breaking change)
- [ ] `make changelog` run and `CHANGELOG.md` committed
- [ ] `make fmt validate lint` pass locally
- [ ] Config shape changed? Schema + `docs/configuration.md` updated
- [ ] Significant decision? ADR added (`docs/adr/`)
- [ ] Runbooks/docs updated for any operational change

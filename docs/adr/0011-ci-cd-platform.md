# 0011 CI/CD platform

- **Status:** Proposed
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

Cluster up/down is manual today (`make cluster-up` / `make cluster-down`). We want start-of-day and
end-of-day automation soon, plus plan-on-PR. The code is in a git repository whose host is expected to
change ([ADR-0018](0018-git-host-neutral-workflow.md)). No CI/CD platform is chosen yet.

## Decision drivers

- No static AWS keys: OIDC federation from CI to an AWS IAM role
- Scheduled runs (cron) for the daily cycle
- Secrets for the Red Hat service account
- Fit with future IDP tooling (for example Backstage, Argo CD)

## Considered options

1. The git host's built-in CI (scheduled pipelines + AWS OIDC)
2. HCP Terraform (runs + state)
3. Another platform (GitLab CI, Jenkins, Tekton / OpenShift Pipelines)

## Decision outcome

Not yet decided. The repo is CI-agnostic: any runner just calls `make` targets with `AWS_*`, `RHCS_*` and
`AUTO_APPROVE=1` set.

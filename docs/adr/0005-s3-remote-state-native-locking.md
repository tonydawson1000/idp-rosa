# 0005 Remote state in S3 with native locking

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

Where should Terraform state live, given a daily destroy/recreate cycle that will soon be automated?

## Decision drivers

- Losing state would leave a billable ROSA cluster orphaned.
- Automation (CI or scheduled jobs) needs shared state.
- State contains secrets (cluster-admin password).
- Several stacks and environments read each other's outputs.

## Considered options

1. Local state, migrate later
2. **S3 backend from day one**
3. HCP Terraform

## Decision outcome

Chosen option: **2**. A dedicated bucket `<prefix>-<account-id>`, created by the `00-bootstrap` stack
(which itself keeps local state, see [runbook](../runbooks/bootstrap-new-account.md)):

- versioning, plus expiry of non-current versions after N days
- SSE-S3 encryption, public access fully blocked, TLS-only bucket policy, `prevent_destroy`
- server access logging to a separate `<bucket>-access-logs` bucket (expires after `state.access_log_retention_days`)
- `use_lockfile = true` (S3 native locking, Terraform ≥ 1.10), so no DynamoDB table
- bucket/key/region passed as partial backend config by `scripts/tf.sh`, so no account id is committed

### Consequences

- Good: state survives laptop loss, supports locking and automation, and has versioned rollback.
- Bad: a one-off bootstrap step, and bootstrap's own state is a local file (recoverable by import).
- Accepted risk: SSE-S3 instead of a customer-managed KMS key (trivy AWS-0132, HIGH). That avoids key management and
  cost for a single-maintainer sandbox; access logging covers who touched state. Recorded in
  [Security scan exceptions](../architecture/security-exceptions.md). Revisit if per-key auditing or CMKs become a requirement.

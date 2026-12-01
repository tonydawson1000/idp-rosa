# Security scan exceptions

Every security-scanner finding we accept is suppressed **inline**, with a `#trivy:ignore:<ID>` comment that gives the
reason, and recorded here. Without an entry on this page, a suppression must not be merged.

Scanner: trivy (`terraform_trivy` pre-commit hook). HIGH and CRITICAL findings block commits; all severities are reviewed.

| ID | Severity | Location | Decision | Reason | Revisit when |
|---|---|---|---|---|---|
| AWS-0132 | HIGH | `stacks/00-bootstrap/main.tf`: state bucket encryption | Accepted risk | SSE-S3 instead of a customer-managed KMS key. The bucket blocks public access, is TLS-only, versioned and access-logged ([ADR-0005](../adr/0005-s3-remote-state-native-locking.md)) | State access must be audited per key, or compliance requires CMKs |
| AWS-0132 | HIGH | `stacks/00-bootstrap/main.tf`: access-log bucket encryption | Not applicable | S3 server access log destinations don't support SSE-KMS | n/a |
| AWS-0089 | LOW | `stacks/00-bootstrap/main.tf`: access-log bucket | Not applicable | A log bucket doesn't log its own access | n/a |
| AWS-0090 | MEDIUM | `stacks/00-bootstrap/main.tf`: access-log bucket | Accepted risk | Log objects are write-once and expire by lifecycle; versioning only adds cost | Logs become audit evidence that must be tamper-proof (consider Object Lock) |
| AWS-0178 | MEDIUM | `stacks/20-network/main.tf`: VPC module | False positive | Flow logs **are** enabled from `config/<env>/network.yaml`. trivy can't read config outside the stack directory (checked by scanning with the flag hard-coded) | Scanning moves to plan output (see below) |
| AWS-0017 | LOW | `stacks/20-network/main.tf`: VPC flow-log group | Accepted risk | CloudWatch Logs default AWS-owned encryption instead of a customer-managed KMS key; flow-log metadata only, 7-day retention, IAM-controlled. Not currently reported by trivy (the log group is created inside the VPC module), recorded from the foundation security review | Flow logs become audit evidence, or compliance requires CMKs (set `flow_log_cloudwatch_log_group_kms_key_id`) |
| AWS-0098 | LOW | `stacks/40-cluster/main.tf`: admin secret | Accepted risk | Default AWS-managed Secrets Manager key; sandbox-only credential recreated daily, IAM-controlled ([ADR-0008](../adr/0008-htpasswd-now-oidc-later.md)) | SSO replaces htpasswd, or the secret outlives the sandbox |

## Fixed findings

| ID | Severity | Fix |
|---|---|---|
| AWS-0089 | LOW | State bucket server access logging to `<state-bucket>-access-logs` (retention: `state.access_log_retention_days`) |
| AWS-0178 | MEDIUM | VPC flow logs to CloudWatch Logs, controlled by `flow_logs` in `config/<env>/network.yaml` |

## Known limitation

trivy scans Terraform **source**. It can't resolve values that come from `config/*.yaml`, so it may miss problems in,
or misjudge, configuration-driven settings. Once credentials are available, add a plan-based scan
(`terraform show -json tfplan | trivy config`) for exact results.

## Adding an exception

1. Prefer fixing. If you can't, put `#trivy:ignore:<ID>` directly above the resource or module, with a comment giving the reason.
2. Add a row above, in the same PR. The `security-reviewer` agent should review it.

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
| AWS-0178 | MEDIUM | `stacks/020-network/main.tf`: VPC module | False positive | Flow logs **are** enabled from `config/<env>/network.yaml`. trivy can't read config outside the stack directory (checked by scanning with the flag hard-coded) | Scanning moves to plan output (see below) |
| AWS-0017 | LOW | `stacks/020-network/main.tf`: VPC flow-log group | Accepted risk | CloudWatch Logs default AWS-owned encryption instead of a customer-managed KMS key; flow-log metadata only, 7-day retention, IAM-controlled. Not currently reported by trivy (the log group is created inside the VPC module), recorded from the foundation security review | Flow logs become audit evidence, or compliance requires CMKs (set `flow_log_cloudwatch_log_group_kms_key_id`) |
| AWS-0098 | LOW | `stacks/500-cluster/main.tf`: admin secret | Accepted risk | Default AWS-managed Secrets Manager key; sandbox-only credential recreated daily, IAM-controlled ([ADR-0008](../adr/0008-htpasswd-now-oidc-later.md)) | SSO replaces htpasswd, or the secret outlives the sandbox |

## Platform exceptions (not scanner findings)

Decisions that would otherwise fail a security review, accepted for the MVP.

| Area | Decision | Reason | Revisit when |
|---|---|---|---|
| GitOps bootstrap login | `make gitops-up` / `gitops-down` use the shared htpasswd `cluster-admin`, with a short-lived token that is revoked on exit ([ADR-0020](../adr/0020-gitops-bootstrap.md)) | No identity provider yet ([ADR-0008](../adr/0008-htpasswd-now-oidc-later.md)); the password never reaches a command line or disk | SSO replaces htpasswd, or a second person runs the bootstrap |
| Argo CD web UI | Public route, OpenShift login only, local admin disabled ([ADR-0020](../adr/0020-gitops-bootstrap.md)) | Needed for demos; no secrets on the platform yet | The platform holds anything sensitive, or the cluster becomes private |
| Argo CD controller rights | Aggregated roles only: read everything, plus the bootstrap's listed roles. To install Crossplane's chart it holds `escalate` and `bind` on the chart's own ClusterRole names, may create ClusterRoleBindings, and may create deployments and secrets in `crossplane-system`, so the pinned chart source is trusted. An admission policy refuses RBAC changes that would widen Argo CD's rights, bind `cluster-admin`, or bind to Argo CD's or built-in identities ([ADR-0021](../adr/0021-argocd-controller-rights-and-account-specific-objects.md), [ADR-0023](../adr/0023-argocd-aggregated-rights-admission-guardrail-and-derived-role-arn.md)) | Installing Crossplane through Argo CD (ADR-0022) | The `platform` cluster deploys to `workloads`, or tenants need their own scope (dedicated instance) |
| `main` approvals | No approving review required: one maintainer, so the person merging is the only human check, including for deletions | One-person team | A second person or team contributes: require code-owner review |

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

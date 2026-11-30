# Runbook: bootstrap a new account

**When:** once per AWS account, after [prerequisites](../getting-started/aws-account-prerequisites.md).
**Creates:** the S3 bucket `<state.bucket_prefix>-<account-id>` that holds every other stack's state, and
`<that bucket>-access-logs`, which receives its server access logs.

## Steps

1. `export AWS_PROFILE=<profile>` and `make preflight` (RHCS failures are fine at this stage).
2. Make sure `tags.owner` and `tags.cost-center` are set in `config/account.yaml`.
3. `make bootstrap`. Review the plan and type `yes`.
4. Note the `state_bucket_name` output.

## About this stack's own state

`00-bootstrap` keeps its state in a **local file** (`stacks/00-bootstrap/terraform.tfstate`, git-ignored)
because the bucket can't store its own creation. That's acceptable: the stack only holds one bucket and its
settings. If the file is lost, rebuild it by importing:

```bash
cd stacks/00-bootstrap && terraform init
B=<bucket name>
terraform import aws_s3_bucket.state "$B"
for r in aws_s3_bucket_ownership_controls aws_s3_bucket_public_access_block aws_s3_bucket_versioning \
         aws_s3_bucket_server_side_encryption_configuration aws_s3_bucket_lifecycle_configuration aws_s3_bucket_policy; do
  terraform import "$r.state" "$B"
done
L="$B-access-logs"
terraform import aws_s3_bucket_logging.state "$B"
terraform import aws_s3_bucket.access_logs "$L"
for r in aws_s3_bucket_ownership_controls aws_s3_bucket_public_access_block \
         aws_s3_bucket_server_side_encryption_configuration aws_s3_bucket_lifecycle_configuration aws_s3_bucket_policy; do
  terraform import "$r.access_logs" "$L"
done
terraform plan   # expect no changes
```

## Never

- Destroy this stack: `scripts/tf.sh` refuses, and the bucket has `prevent_destroy`.
- Store anything other than Terraform state in the bucket.

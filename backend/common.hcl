# Shared S3 backend settings (ADR-0005). The Makefile adds:
#   bucket = <state.bucket_prefix>-<aws-account-id>   (resolved at runtime; never committed)
#   key    = <project>/<env|account>/<stack>/terraform.tfstate
encrypt      = true
use_lockfile = true # S3 native locking; no DynamoDB table needed

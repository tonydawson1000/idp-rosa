output "state_bucket_name" {
  description = "Name of the S3 bucket holding Terraform state for every other stack."
  value       = aws_s3_bucket.state.bucket
}

output "access_log_bucket_name" {
  description = "Name of the S3 bucket receiving server access logs for the state bucket."
  value       = aws_s3_bucket.access_logs.bucket
}

output "region" {
  description = "Region of the state bucket."
  value       = local.account.region
}

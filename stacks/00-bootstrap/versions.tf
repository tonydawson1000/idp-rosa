terraform {
  required_version = ">= 1.10.0" # S3 native state locking (use_lockfile)

  # Local state on purpose: this stack creates the remote state bucket (chicken-and-egg).
  # See docs/adr/0005-s3-remote-state-native-locking.md.

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
  }
}

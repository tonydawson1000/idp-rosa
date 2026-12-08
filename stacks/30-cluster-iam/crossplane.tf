# Crossplane's AWS identity (ADR-0022, ADR-0023): one IAM role that the S3 provider's fixed service account assumes
# with a web-identity token from this stack's OIDC provider. Kept across cluster rebuilds, like the OIDC config it
# trusts. No access keys exist. Only created when config/<env>/crossplane.yaml exists.

locals {
  crossplane_enabled = local.crossplane != null
  # Issuer host and path, without https:// (the IAM condition keys use it).
  oidc_issuer = trimprefix(module.oidc.oidc_endpoint_url, "https://")

  # Every bucket the provider may create or change. IAM's `*` also matches `/`, so this pattern matches object ARNs
  # too: object actions are therefore never allowed below, and are denied explicitly.
  crossplane_bucket_arn = local.crossplane_enabled ? "arn:${data.aws_partition.current.partition}:s3:::${local.crossplane.bucket_prefix}-*" : ""

  # Bucket-level actions only: what the S3 provider calls to create, read, configure and delete a bucket and its
  # settings (public access block, ownership, encryption, versioning, lifecycle, tags, policy). Removing a setting
  # uses its Put action. Reads cover every setting the provider refreshes. No object, ACL-write or account actions.
  crossplane_bucket_actions = [
    "s3:DeleteBucket",
    "s3:DeleteBucketPolicy",
    "s3:GetAccelerateConfiguration",
    "s3:GetBucketAcl",
    "s3:GetBucketCORS",
    "s3:GetBucketLocation",
    "s3:GetBucketLogging",
    "s3:GetBucketNotification",
    "s3:GetBucketObjectLockConfiguration",
    "s3:GetBucketOwnershipControls",
    "s3:GetBucketPolicy",
    "s3:GetBucketPolicyStatus",
    "s3:GetBucketPublicAccessBlock",
    "s3:GetBucketRequestPayment",
    "s3:GetBucketTagging",
    "s3:GetBucketVersioning",
    "s3:GetBucketWebsite",
    "s3:GetEncryptionConfiguration",
    "s3:GetLifecycleConfiguration",
    "s3:GetReplicationConfiguration",
    "s3:ListBucket",
    "s3:PutBucketOwnershipControls",
    "s3:PutBucketPolicy",
    "s3:PutBucketPublicAccessBlock",
    "s3:PutBucketTagging",
    "s3:PutBucketVersioning",
    "s3:PutEncryptionConfiguration",
    "s3:PutLifecycleConfiguration",
  ]
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

# Who may assume the role: exactly the provider's service account, with the STS audience, through this stack's OIDC
# provider. Any other pod, namespace or cluster built on another OIDC config is refused.
data "aws_iam_policy_document" "crossplane_trust" {
  count = local.crossplane_enabled ? 1 : 0

  statement {
    sid     = "CrossplaneS3ProviderWebIdentity"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/${local.oidc_issuer}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:sub"
      values   = ["system:serviceaccount:${local.crossplane.provider.namespace}:${local.crossplane.provider.service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

# Statements shared by the permissions policy and the permission boundary, so the boundary allows exactly what the
# role is given and nothing else can be attached on top of it.
data "aws_iam_policy_document" "crossplane_s3" {
  count = local.crossplane_enabled ? 1 : 0

  statement {
    sid       = "BucketsUnderPrefix"
    effect    = "Allow"
    actions   = local.crossplane_bucket_actions
    resources = [local.crossplane_bucket_arn]

    # Bucket ARNs carry no account: never act on another account's bucket that happens to share the prefix.
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  # New buckets only in the account region.
  statement {
    sid       = "CreateBucketsUnderPrefixInRegion"
    effect    = "Allow"
    actions   = ["s3:CreateBucket"]
    resources = [local.crossplane_bucket_arn]

    condition {
      test     = "StringEquals"
      variable = "s3:LocationConstraint"
      values   = [local.account.region]
    }
  }

  # Never any object, whatever the bucket.
  statement {
    sid       = "DenyObjects"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = ["arn:${data.aws_partition.current.partition}:s3:::*/*"]
  }

  # Never ACLs (ownership is BucketOwnerEnforced) or the account's Block Public Access. Account-level actions only
  # match a statement whose resource is "*".
  statement {
    sid       = "DenyAclsAndAccountSettings"
    effect    = "Deny"
    actions   = ["s3:PutBucketAcl", "s3:PutObjectAcl", "s3:PutAccountPublicAccessBlock"]
    resources = ["*"]
  }
}

data "aws_iam_policy_document" "crossplane_boundary" {
  count = local.crossplane_enabled ? 1 : 0

  source_policy_documents = [data.aws_iam_policy_document.crossplane_s3[0].json]

  statement {
    sid       = "DenyIdentityAndOrganizations"
    effect    = "Deny"
    actions   = ["iam:*", "sts:*", "organizations:*"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "crossplane_boundary" {
  count = local.crossplane_enabled ? 1 : 0

  name        = "${local.crossplane.role_name}-boundary"
  description = "Permission boundary for Crossplane's S3 provider: bucket actions under its prefix only (ADR-0022)."
  policy      = data.aws_iam_policy_document.crossplane_boundary[0].json

  depends_on = [terraform_data.config_guard]
}

resource "aws_iam_role" "crossplane" {
  count = local.crossplane_enabled ? 1 : 0

  name                 = local.crossplane.role_name
  description          = "Crossplane S3 provider on ${local.cluster.cluster_name}: buckets under ${local.crossplane.bucket_prefix}-* (ADR-0022)."
  assume_role_policy   = data.aws_iam_policy_document.crossplane_trust[0].json
  permissions_boundary = aws_iam_policy.crossplane_boundary[0].arn
  max_session_duration = 3600

  depends_on = [terraform_data.config_guard]
}

resource "aws_iam_role_policy" "crossplane_s3" {
  count = local.crossplane_enabled ? 1 : 0

  name   = "s3-buckets-under-prefix"
  role   = aws_iam_role.crossplane[0].id
  policy = data.aws_iam_policy_document.crossplane_s3[0].json
}

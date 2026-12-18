# The AWS virtual machine golden path's identities (ADR-0026). Kept across cluster rebuilds, like the OIDC provider
# they trust (stack 030). No access keys exist. The S3 provider's role is in crossplane-s3.tf (ADR-0030).
#
# - EC2 provider role: run, change and terminate only the platform's VMs, of the configured sizes and images, in the
#   sandbox VPC's private subnets; security groups in that VPC with no inbound rules.
# - Secrets Manager provider role: create and delete the VMs' admin secrets, never read or write a value.
# - VM instance role: what every VM runs as. Session Manager, and writing (not reading) admin secrets.

locals {
  partition  = data.aws_partition.current.partition
  account_id = data.aws_caller_identity.current.account_id
  region     = local.account.region
  ec2_arn    = "arn:${local.partition}:ec2:${local.region}:${local.account_id}"

  oidc_issuer       = trimprefix(data.terraform_remote_state.cluster_iam.outputs.oidc_endpoint_url, "https://")
  oidc_provider_arn = "arn:${local.partition}:iam::${local.account_id}:oidc-provider/${local.oidc_issuer}"

  vpc_arn      = "${local.ec2_arn}:vpc/${data.terraform_remote_state.network.outputs.vpc_id}"
  subnet_arns  = [for id in data.terraform_remote_state.network.outputs.private_subnet_ids : "${local.ec2_arn}:subnet/${id}"]
  image_arns   = [for id in values(local.vm.images) : "arn:${local.partition}:ec2:${local.region}::image/${id}"]
  secrets_arn  = "arn:${local.partition}:secretsmanager:${local.region}:${local.account_id}:secret:${local.vm.secret_prefix}/*"
  vm_role_arn  = "arn:${local.partition}:iam::${local.account_id}:role/${local.vm.roles.vm_instance}"
  vm_profile   = "arn:${local.partition}:iam::${local.account_id}:instance-profile/${local.vm.roles.vm_instance}"
  sizes        = distinct(values(local.vm.sizes))
  managed_tags = { "aws:RequestTag/idp:managed-by" = "crossplane", "aws:RequestTag/idp:env" = var.env }
  owned_tags   = { "aws:ResourceTag/idp:managed-by" = "crossplane", "aws:ResourceTag/idp:env" = var.env }

  providers = {
    ec2     = { role = local.vm.roles.ec2_provider, service_account = local.vm.provider.ec2_service_account }
    secrets = { role = local.vm.roles.secrets_provider, service_account = local.vm.provider.secrets_service_account }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

# Who may assume each provider role: exactly that provider's service account, with the STS audience, through stack 030's
# OIDC provider.
data "aws_iam_policy_document" "trust" {
  for_each = local.providers

  statement {
    sid     = "CrossplaneProviderWebIdentity"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:sub"
      values   = ["system:serviceaccount:${local.vm.provider.namespace}:${each.value.service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

# ---- EC2 provider ---------------------------------------------------------------------------------------------------

data "aws_iam_policy_document" "ec2" {
  # Reads: describe calls don't support resource-level limits.
  statement {
    sid       = "Describe"
    effect    = "Allow"
    actions   = ["ec2:Describe*"]
    resources = ["*"]
  }

  # Launch: the new instance must be an allowed size, IMDSv2 only (hop limit 1), default tenancy, with the VM instance
  # profile, the platform tags and a ttl tag.
  statement {
    sid       = "RunInstancesInstance"
    effect    = "Allow"
    actions   = ["ec2:RunInstances"]
    resources = ["${local.ec2_arn}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "ec2:InstanceType"
      values   = local.sizes
    }
    condition {
      test     = "StringEquals"
      variable = "ec2:MetadataHttpTokens"
      values   = ["required"]
    }
    condition {
      test     = "NumericLessThanEquals"
      variable = "ec2:MetadataHttpPutResponseHopLimit"
      values   = ["1"]
    }
    condition {
      test     = "ArnEquals"
      variable = "ec2:InstanceProfile"
      values   = [local.vm_profile]
    }
    condition {
      test     = "StringEquals"
      variable = "ec2:Tenancy"
      values   = ["default"]
    }
    # Every VM says when it should be deleted (make cost-check reports overdue ones).
    condition {
      test     = "Null"
      variable = "aws:RequestTag/ttl"
      values   = ["false"]
    }
    dynamic "condition" {
      for_each = local.managed_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }

  # ...its root volume: encrypted gp3 within the disk limit, tagged.
  statement {
    sid       = "RunInstancesVolume"
    effect    = "Allow"
    actions   = ["ec2:RunInstances"]
    resources = ["${local.ec2_arn}:volume/*"]

    condition {
      test     = "Bool"
      variable = "ec2:Encrypted"
      values   = ["true"]
    }
    condition {
      test     = "StringEquals"
      variable = "ec2:VolumeType"
      values   = ["gp3"]
    }
    condition {
      test     = "NumericLessThanEquals"
      variable = "ec2:VolumeSize"
      values   = [tostring(local.vm.disk_gb.max)]
    }
    dynamic "condition" {
      for_each = local.managed_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }

  # ...its network interface, only in the sandbox VPC's private subnets.
  statement {
    sid       = "RunInstancesNetworkInterface"
    effect    = "Allow"
    actions   = ["ec2:RunInstances"]
    resources = ["${local.ec2_arn}:network-interface/*"]

    condition {
      test     = "ArnEquals"
      variable = "ec2:Subnet"
      values   = local.subnet_arns
    }
  }

  # ...the subnets, the configured images, and security groups the platform made in that VPC.
  statement {
    sid       = "RunInstancesPlacement"
    effect    = "Allow"
    actions   = ["ec2:RunInstances"]
    resources = concat(local.subnet_arns, local.image_arns)
  }

  statement {
    sid       = "RunInstancesSecurityGroup"
    effect    = "Allow"
    actions   = ["ec2:RunInstances"]
    resources = ["${local.ec2_arn}:security-group/*"]

    condition {
      test     = "ArnEquals"
      variable = "ec2:Vpc"
      values   = [local.vpc_arn]
    }
    dynamic "condition" {
      for_each = local.owned_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }

  # Hand the VM instance role to EC2, and nothing else to anything.
  statement {
    sid       = "PassVmRole"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [local.vm_role_arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }

  # Change, stop, start and terminate only the platform's own instances. A type change must stay an allowed size. The
  # instance must also run as the VM instance profile (ADR-0028): tags alone could be copied onto a look-alike that a
  # rebuild then adopts. (ec2:Vpc isn't a condition key on instances, so the VPC can't be checked here.)
  statement {
    sid    = "ManageOwnInstances"
    effect = "Allow"
    actions = [
      "ec2:ModifyInstanceAttribute",
      "ec2:StartInstances",
      "ec2:StopInstances",
      "ec2:TerminateInstances",
    ]
    resources = ["${local.ec2_arn}:instance/*"]

    dynamic "condition" {
      for_each = local.owned_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
    condition {
      test     = "StringEqualsIfExists"
      variable = "ec2:Attribute/InstanceType"
      values   = local.sizes
    }
    condition {
      test     = "ArnEquals"
      variable = "ec2:InstanceProfile"
      values   = [local.vm_profile]
    }
  }

  # Security groups: created only in the sandbox VPC with the platform tags; changed and deleted only when the
  # platform's. Outbound rules only: inbound is denied below.
  statement {
    sid       = "CreateSecurityGroup"
    effect    = "Allow"
    actions   = ["ec2:CreateSecurityGroup"]
    resources = [local.vpc_arn]
  }

  statement {
    sid       = "CreateTaggedSecurityGroup"
    effect    = "Allow"
    actions   = ["ec2:CreateSecurityGroup"]
    resources = ["${local.ec2_arn}:security-group/*"]

    dynamic "condition" {
      for_each = local.managed_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }

  statement {
    sid    = "ManageOwnSecurityGroups"
    effect = "Allow"
    actions = [
      "ec2:AuthorizeSecurityGroupEgress",
      "ec2:DeleteSecurityGroup",
      "ec2:ModifySecurityGroupRules",
      "ec2:RevokeSecurityGroupEgress",
      "ec2:UpdateSecurityGroupRuleDescriptionsEgress",
    ]
    resources = ["${local.ec2_arn}:security-group/*"]

    condition {
      test     = "ArnEquals"
      variable = "ec2:Vpc"
      values   = [local.vpc_arn]
    }
    dynamic "condition" {
      for_each = local.owned_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }

  # Rules created with tags (the egress rule resource) are their own ARNs.
  statement {
    sid       = "TaggedSecurityGroupRules"
    effect    = "Allow"
    actions   = ["ec2:AuthorizeSecurityGroupEgress", "ec2:ModifySecurityGroupRules", "ec2:RevokeSecurityGroupEgress"]
    resources = ["${local.ec2_arn}:security-group-rule/*"]
  }

  # Tags: only as part of creating something, or on what the platform already owns.
  statement {
    sid       = "TagOnCreate"
    effect    = "Allow"
    actions   = ["ec2:CreateTags"]
    resources = ["${local.ec2_arn}:*/*"]

    condition {
      test     = "StringEquals"
      variable = "ec2:CreateAction"
      values   = ["RunInstances", "CreateSecurityGroup", "AuthorizeSecurityGroupEgress"]
    }
  }

  statement {
    sid       = "RetagOwn"
    effect    = "Allow"
    actions   = ["ec2:CreateTags", "ec2:DeleteTags"]
    resources = ["${local.ec2_arn}:*/*"]

    dynamic "condition" {
      for_each = local.owned_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
    # The ownership tags themselves are never removed or changed after creation.
    condition {
      test     = "ForAllValues:StringNotEquals"
      variable = "aws:TagKeys"
      values   = ["idp:managed-by", "idp:env"]
    }
  }

  # Never: inbound rules, public addresses, key pairs, a different instance profile, weaker metadata settings after
  # launch (IMDSv2 is fixed at launch: change it by replacing the VM), or launch template data.
  statement {
    sid    = "DenyInboundPublicAndKeys"
    effect = "Deny"
    actions = [
      "ec2:AllocateAddress",
      "ec2:AssociateAddress",
      "ec2:AssociateIamInstanceProfile",
      "ec2:AuthorizeSecurityGroupIngress",
      "ec2:CreateKeyPair",
      "ec2:DescribeLaunchTemplateVersions",
      "ec2:GetLaunchTemplateData",
      "ec2:ImportKeyPair",
      "ec2:ModifyInstanceMetadataOptions",
      "ec2:ReplaceIamInstanceProfileAssociation",
    ]
    resources = ["*"]
  }

  # Other instances' attributes (user data: on ROSA nodes, their bootstrap material) stay unreadable.
  statement {
    sid       = "DenyForeignInstanceAttributes"
    effect    = "Deny"
    actions   = ["ec2:DescribeInstanceAttribute"]
    resources = ["${local.ec2_arn}:instance/*"]

    condition {
      test     = "StringNotEquals"
      variable = "aws:ResourceTag/idp:managed-by"
      values   = ["crossplane"]
    }
  }

  # A VM only ever joins the platform's own security groups, at launch or later: never the cluster's or the default.
  statement {
    sid       = "DenyForeignSecurityGroups"
    effect    = "Deny"
    actions   = ["ec2:ModifyInstanceAttribute", "ec2:RunInstances"]
    resources = ["${local.ec2_arn}:security-group/*"]

    condition {
      test     = "StringNotEquals"
      variable = "aws:ResourceTag/idp:managed-by"
      values   = ["crossplane"]
    }
  }

  statement {
    sid       = "DenyPublicIp"
    effect    = "Deny"
    actions   = ["ec2:RunInstances"]
    resources = ["${local.ec2_arn}:network-interface/*"]

    condition {
      test     = "Bool"
      variable = "ec2:AssociatePublicIpAddress"
      values   = ["true"]
    }
  }
}

# ---- Secrets Manager provider ---------------------------------------------------------------------------------------

data "aws_iam_policy_document" "secrets" {
  statement {
    sid       = "CreateTaggedSecrets"
    effect    = "Allow"
    actions   = ["secretsmanager:CreateSecret", "secretsmanager:TagResource"]
    resources = [local.secrets_arn]

    dynamic "condition" {
      for_each = local.managed_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }

  statement {
    sid    = "ManageOwnSecrets"
    effect = "Allow"
    actions = [
      "secretsmanager:DeleteSecret",
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetResourcePolicy",
    ]
    resources = [local.secrets_arn]

    dynamic "condition" {
      for_each = local.owned_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }

  # Retag own secrets, but never remove or change the ownership tags.
  statement {
    sid       = "RetagOwnSecrets"
    effect    = "Allow"
    actions   = ["secretsmanager:TagResource", "secretsmanager:UntagResource"]
    resources = [local.secrets_arn]

    dynamic "condition" {
      for_each = local.owned_tags
      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
    condition {
      test     = "ForAllValues:StringNotEquals"
      variable = "aws:TagKeys"
      values   = ["idp:managed-by", "idp:env"]
    }
  }

  # Never a value, read or written (UpdateSecret can write one), and never a resource policy that could grant one.
  statement {
    sid    = "DenyValuesAndPolicies"
    effect = "Deny"
    actions = [
      "secretsmanager:BatchGetSecretValue",
      "secretsmanager:DeleteResourcePolicy",
      "secretsmanager:GetSecretValue",
      "secretsmanager:PutResourcePolicy",
      "secretsmanager:PutSecretValue",
      "secretsmanager:RestoreSecret",
      "secretsmanager:UpdateSecret",
    ]
    resources = ["*"]
  }
}

# ---- Provider roles, each with a boundary equal to its permissions ---------------------------------------------------

locals {
  provider_policies = {
    ec2     = data.aws_iam_policy_document.ec2.json
    secrets = data.aws_iam_policy_document.secrets.json
  }
}

data "aws_iam_policy_document" "boundary" {
  for_each = local.providers

  source_policy_documents = [local.provider_policies[each.key]]

  statement {
    sid       = "DenyAccountAndIdentityChanges"
    effect    = "Deny"
    actions   = ["sts:*", "organizations:*", "iam:Add*", "iam:Attach*", "iam:Create*", "iam:Delete*", "iam:Detach*", "iam:Put*", "iam:Remove*", "iam:Set*", "iam:Tag*", "iam:Untag*", "iam:Update*", "iam:Upload*"]
    resources = ["*"]
  }

  statement {
    sid           = "DenyPassingOtherRoles"
    effect        = "Deny"
    actions       = ["iam:PassRole"]
    not_resources = [local.vm_role_arn]
  }
}

resource "aws_iam_policy" "boundary" {
  for_each = local.providers

  name        = "${each.value.role}-boundary"
  description = "Permission boundary for Crossplane's ${each.key} provider (VM golden path, ADR-0026)."
  policy      = data.aws_iam_policy_document.boundary[each.key].json

  depends_on = [terraform_data.config_guard]
}

resource "aws_iam_role" "provider" {
  for_each = local.providers

  name                 = each.value.role
  description          = "Crossplane ${each.key} provider on ${local.cluster.cluster_name}: VM golden path (ADR-0026)."
  assume_role_policy   = data.aws_iam_policy_document.trust[each.key].json
  permissions_boundary = aws_iam_policy.boundary[each.key].arn
  max_session_duration = 3600

  depends_on = [terraform_data.config_guard]
}

resource "aws_iam_role_policy" "provider" {
  for_each = local.providers

  name   = "vm-golden-path"
  role   = aws_iam_role.provider[each.key].id
  policy = local.provider_policies[each.key]
}

# ---- VM instance role ----------------------------------------------------------------------------------------------

data "aws_iam_policy_document" "vm_trust" {
  statement {
    sid     = "Ec2"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "vm" {
  # First boot writes the admin password. Write only: no VM can read a secret.
  statement {
    sid       = "WriteAdminSecret"
    effect    = "Allow"
    actions   = ["secretsmanager:PutSecretValue"]
    resources = [local.secrets_arn]
  }
}

resource "aws_iam_role" "vm" {
  name               = local.vm.roles.vm_instance
  description        = "Every golden-path VM on ${local.cluster.cluster_name}: Session Manager, write its admin secret (ADR-0026)."
  assume_role_policy = data.aws_iam_policy_document.vm_trust.json

  depends_on = [terraform_data.config_guard]
}

resource "aws_iam_role_policy_attachment" "vm_ssm" {
  role       = aws_iam_role.vm.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "vm" {
  name   = "write-admin-secret"
  role   = aws_iam_role.vm.id
  policy = data.aws_iam_policy_document.vm.json
}

resource "aws_iam_instance_profile" "vm" {
  name = local.vm.roles.vm_instance
  role = aws_iam_role.vm.name
}

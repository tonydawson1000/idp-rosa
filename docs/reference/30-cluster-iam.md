## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.10.0 |
| aws | ~> 6.74 |
| rhcs | ~> 1.7.14 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| oidc | terraform-redhat/rosa-hcp/rhcs//modules/oidc-config-and-provider | 1.7.7 |
| operator\_roles | terraform-redhat/rosa-hcp/rhcs//modules/operator-roles | 1.7.7 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_iam_policy.crossplane_boundary](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_role.crossplane](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.crossplane_s3](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [terraform_data.config_guard](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_iam_policy_document.crossplane_boundary](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.crossplane_s3](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.crossplane_trust](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| env | Environment name; selects config/<env>/. Set by the Makefile (TF\_VAR\_env). | `string` | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| crossplane\_bucket\_prefix | Prefix every Crossplane bucket name starts with, or null when not configured. |
| crossplane\_role\_name | IAM role Crossplane's S3 provider assumes (make gitops-up builds the ARN), or null when not configured. |
| oidc\_config\_id | Red Hat OIDC config id (consumed by 40-cluster). |
| oidc\_endpoint\_url | OIDC issuer URL. |
| operator\_role\_prefix | Operator role prefix (consumed by 40-cluster). |

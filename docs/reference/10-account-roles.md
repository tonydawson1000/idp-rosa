## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.10.0 |
| aws | ~> 6.74 |
| rhcs | ~> 1.7.14 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| account\_roles | terraform-redhat/rosa-hcp/rhcs//modules/account-iam-resources | 1.7.7 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_budgets_budget.monthly](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/budgets_budget) | resource |
| [terraform_data.config_guard](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| budget\_alert\_emails | Budget alert recipients. Kept out of git (no personal data in the repo): set TF\_VAR\_budget\_alert\_emails, e.g. '["team@example.com"]'. | `list(string)` | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| account\_role\_prefix | Prefix of the ROSA HCP account roles (consumed by 40-cluster). |
| account\_roles\_arn | Map of ROSA HCP account role ARNs. |
| path | IAM path of the account roles. |

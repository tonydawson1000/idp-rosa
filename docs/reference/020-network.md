## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.10.0 |
| aws | ~> 6.74 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| vpc | terraform-aws-modules/vpc/aws | 6.9.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [terraform_data.config_guard](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| env | Environment name; selects config/<env>/. Set by the Makefile (TF\_VAR\_env). | `string` | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| availability\_zones | AZs the subnets are in. |
| private\_subnet\_ids | Private subnet ids (worker nodes). |
| public\_subnet\_ids | Public subnet ids (public load balancers). |
| vpc\_cidr | VPC CIDR (used as the cluster machine CIDR). |
| vpc\_id | VPC id. |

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



## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| env | Environment name; selects config/<env>/. Set by the Makefile (TF\_VAR\_env). | `string` | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| oidc\_config\_id | Red Hat OIDC config id (consumed by 500-cluster). |
| oidc\_endpoint\_url | OIDC issuer URL. |
| operator\_role\_prefix | Operator role prefix (consumed by 500-cluster). |

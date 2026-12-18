## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.10.0 |
| aws | ~> 6.74 |
| random | ~> 3.7 |
| rhcs | ~> 1.7.14 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| cluster | terraform-redhat/rosa-hcp/rhcs//modules/rosa-cluster-hcp | 1.7.7 |
| machine\_pools | terraform-redhat/rosa-hcp/rhcs//modules/machine-pool | 1.7.7 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_secretsmanager_secret.admin](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret) | resource |
| [aws_secretsmanager_secret_version.admin](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret_version) | resource |
| [random_password.admin](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/password) | resource |
| [terraform_data.config_guard](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [terraform_remote_state.account_roles](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/data-sources/remote_state) | data source |
| [terraform_remote_state.cluster_iam](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/data-sources/remote_state) | data source |
| [terraform_remote_state.network](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/data-sources/remote_state) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| env | Environment name; selects config/<env>/. Set by the Makefile (TF\_VAR\_env). | `string` | n/a | yes |
| state\_bucket | Remote state bucket, used to read lower layers. Set by the Makefile (TF\_VAR\_state\_bucket). | `string` | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| admin\_secret\_name | Secrets Manager secret holding the cluster-admin credentials (null if admin.create=false). |
| cluster\_api\_url | OpenShift API URL (for `oc login`). |
| cluster\_console\_url | OpenShift web console URL. |
| cluster\_id | OCM cluster id. |
| cluster\_version | Current OpenShift version. |

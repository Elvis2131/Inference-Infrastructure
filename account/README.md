# Account Stack (`account/`)

Root stack for resources that exist **once per AWS account and region** and are shared by every cluster and environment. It has its own state, so adding a second cluster or environment never creates a duplicate, and never destroys a shared resource.

| Resource | Why it is account-wide |
| --- | --- |
| ECR pull-through cache rule for `public.ecr.aws` (prefix `ecr-public`) | One rule per prefix per region. Clusters reference cached images as `<account>.dkr.ecr.<region>.amazonaws.com/ecr-public/...`. |
| Network Flow Monitor scope (this account, this region) | Monitors for every cluster are created in it (`modules/eks`, `network_flow_monitor_scope_arn`). |
| AWS Budget (monthly cost) with email alerts | Alerts at 80% and 100% of actual spend, and when the month's forecast passes 100%. |

## Usage

Apply this stack before any environment; environments read its outputs through `terraform_remote_state`.

```sh
cd account
cp terraform.tfvars.example terraform.tfvars   # set monthly_budget_usd and budget_alert_emails
terraform init
terraform apply
```

Each address in `budget_alert_emails` gets an email from AWS asking it to confirm the subscription. No alerts are delivered until it is confirmed.

## Moving existing resources here

Up to this change, the ECR cache rule and the Network Flow Monitor scope were created by `modules/eks`. `environments/dev/moves.tf` drops them from the dev state without destroying them (`removed` blocks). If they exist in your account, import them here **before** applying dev:

```sh
terraform import aws_ecr_pull_through_cache_rule.ecr_public ecr-public
terraform import aws_networkflowmonitor_scope.this <scope-id>    # aws networkflowmonitor list-scopes
terraform plan                                                   # expect no destroy and no replacement
```

Import blocks are not used, because they fail when the object does not exist, which is the case for a fresh account.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.9.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | ~> 6.21 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | ~> 6.21 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_budgets_budget.monthly](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/budgets_budget) | resource |
| [aws_ecr_pull_through_cache_rule.ecr_public](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecr_pull_through_cache_rule) | resource |
| [aws_networkflowmonitor_scope.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/networkflowmonitor_scope) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_additional_tags"></a> [additional\_tags](#input\_additional\_tags) | Tag maps appended to the default tags. | `list(map(string))` | `[]` | no |
| <a name="input_aws_region"></a> [aws\_region](#input\_aws\_region) | Region of the regional account resources (ECR pull-through cache rule, Network Flow Monitor scope). Use the clusters' region. | `string` | `"us-east-1"` | no |
| <a name="input_budget_alert_emails"></a> [budget\_alert\_emails](#input\_budget\_alert\_emails) | Email addresses that receive budget alerts. | `list(string)` | n/a | yes |
| <a name="input_monthly_budget_usd"></a> [monthly\_budget\_usd](#input\_monthly\_budget\_usd) | Monthly cost budget for the whole account, in USD. | `number` | n/a | yes |
| <a name="input_project"></a> [project](#input\_project) | Project name, applied as the Project tag and used in resource names. | `string` | `"inference"` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_budget_name"></a> [budget\_name](#output\_budget\_name) | Name of the monthly cost budget. |
| <a name="output_ecr_pull_through_cache_prefix"></a> [ecr\_pull\_through\_cache\_prefix](#output\_ecr\_pull\_through\_cache\_prefix) | Repository prefix of the public.ecr.aws pull-through cache rule. |
| <a name="output_network_flow_monitor_scope_arn"></a> [network\_flow\_monitor\_scope\_arn](#output\_network\_flow\_monitor\_scope\_arn) | ARN of the account's Network Flow Monitor scope; clusters create their monitors in it. |
<!-- END_TF_DOCS -->

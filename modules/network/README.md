# Network Module (`modules/network`)

Provisions the foundational AWS VPC networking layer for running EKS-based inference workloads inside private subnets with private AWS service connectivity.

## Architecture

- **Capacity-Driven VPC & Subnets**: Sizes the VPC and subnets automatically from `estimated_resources`, `public_subnet_count` (default `2`), and `private_subnet_count` (default `2`), while still allowing explicit `vpc_cidr`, `public_subnet_cidrs`, and `private_subnet_cidrs` overrides.
- **EKS Load Balancer Discovery**:
  - Public subnets carry `kubernetes.io/role/elb = "1"` with `map_public_ip_on_launch = false` by default.
  - Private subnets carry `kubernetes.io/role/internal-elb = "1"` for EKS worker nodes, inference pods, and internal load balancers.
- **Routing & NAT**:
  - Public route table routes `0.0.0.0/0` to the Internet Gateway.
  - Dedicated private route tables route `0.0.0.0/0` to distributed NAT Gateways (`single_nat_gateway = false`), a shared NAT Gateway (`single_nat_gateway = true`), or operate air-gapped (`enable_nat_gateway = false`).
- **Private VPC Endpoints (`enable_default_vpc_endpoints`, `vpc_endpoints`)**:
  - `enable_default_vpc_endpoints = true` (default) enables the endpoints an EKS cluster needs to run without NAT/internet egress: `"s3"` (Gateway), `"ecr"` (`ecr.api`, `ecr.dkr`), `"eks"`, `"eks-auth"`, `"ec2"`, `"sts"` and `"ssm"` (`ssm`, `ssmmessages`, `ec2messages` — required for Session Manager access to private instances such as the bastion host). `"logs"`, `"elasticloadbalancing"` and `"autoscaling"` are left out until something in the cluster uses them (CloudWatch agents, the AWS Load Balancer Controller, Cluster Autoscaler); add them through `vpc_endpoints`. With a NAT gateway the interface endpoints are optional: set `enable_default_vpc_endpoints = false` and `vpc_endpoints = ["s3"]` to keep only the free S3 gateway endpoint (as dev does). `"bedrock"` (`bedrock`, `bedrock-runtime`) remains available as an opt-in alias via `vpc_endpoints`.
  - `vpc_endpoints` (`default = []`) accepts additional AWS service prefixes (e.g. `["bedrock", "kms"]`) to append to the defaults, or acts as the full explicit list when `enable_default_vpc_endpoints = false`. Both short prefixes and `com.amazonaws.<region>.<service>` names are accepted.
  - **Endpoint Security Group** permitting TCP port `443` exclusively from `vpc_endpoint_allowed_cidr_blocks` (defaults to the effective VPC CIDR).
- **Centralized Default Tags**: Applies `Project`, `ManagedBy = "terraform"`, and `Module = "network"` to all taggable resources, appended with any maps supplied in `additional_tags`.

## Usage

```hcl
module "network" {
  source = "../../modules/network"

  project                      = "inference-prod"
  estimated_resources          = 200
  public_subnet_count          = 2
  private_subnet_count         = 2
  enable_default_vpc_endpoints = true
  vpc_endpoints                = ["sts"]
  additional_tags = [
    { Owner = "ml-platform" },
    { CostCenter = "ai-inference" }
  ]
}
```

## Testing

- **Unit tests** (`tests/unit.tftest.hcl`): Uses Terraform's native `terraform test` framework with `mock_provider "aws"`.
- **BDD tests** (`tests/bdd/`): Gherkin feature specifications in `tests/bdd/features/network.feature` executed against Terraform via `python3 modules/network/tests/bdd/run_bdd.py`.

```sh
terraform -chdir=modules/network init
terraform -chdir=modules/network validate
terraform -chdir=modules/network test
python3 modules/network/tests/bdd/run_bdd.py
```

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
| [aws_default_security_group.default](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/default_security_group) | resource |
| [aws_eip.nat](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eip) | resource |
| [aws_internet_gateway.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/internet_gateway) | resource |
| [aws_nat_gateway.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/nat_gateway) | resource |
| [aws_route.private_nat](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route) | resource |
| [aws_route.public_internet](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route) | resource |
| [aws_route_table.private](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route_table) | resource |
| [aws_route_table.public](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route_table) | resource |
| [aws_route_table_association.private](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route_table_association) | resource |
| [aws_route_table_association.public](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route_table_association) | resource |
| [aws_security_group.vpc_endpoints](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_subnet.private](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/subnet) | resource |
| [aws_subnet.public](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/subnet) | resource |
| [aws_vpc.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc) | resource |
| [aws_vpc_endpoint.interface](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_endpoint) | resource |
| [aws_vpc_endpoint.s3_gateway](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_endpoint) | resource |
| [aws_vpc_security_group_egress_rule.vpc_endpoints_vpc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.vpc_endpoints_https](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_availability_zones.available](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/availability_zones) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_additional_tags"></a> [additional\_tags](#input\_additional\_tags) | List of tag maps appended to the module's central default tags. | `list(map(string))` | `[]` | no |
| <a name="input_allowed_availability_zone_suffixes"></a> [allowed\_availability\_zone\_suffixes](#input\_allowed\_availability\_zone\_suffixes) | Zone-name suffixes (e.g. "a" for us-east-1a) eligible for automatic AZ selection when availability\_zones is empty. Pins the zone set so newly launched AZs are never picked up implicitly. | `list(string)` | <pre>[<br/>  "a",<br/>  "b",<br/>  "c",<br/>  "d",<br/>  "e",<br/>  "f"<br/>]</pre> | no |
| <a name="input_availability_zones"></a> [availability\_zones](#input\_availability\_zones) | Optional list of availability zones. Defaults to available zones in the active region. | `list(string)` | `[]` | no |
| <a name="input_enable_default_vpc_endpoints"></a> [enable\_default\_vpc\_endpoints](#input\_enable\_default\_vpc\_endpoints) | Whether to create the default AWS VPC endpoints for a private-network EKS cluster (s3, ecr, eks, eks-auth, ec2, sts, ssm incl. ssmmessages/ec2messages). Needed when nodes have no NAT; with NAT they keep AWS API traffic private and off the NAT gateway. | `bool` | `true` | no |
| <a name="input_enable_nat_gateway"></a> [enable\_nat\_gateway](#input\_enable\_nat\_gateway) | Whether to provision NAT gateways for outbound internet access from private subnets. | `bool` | `true` | no |
| <a name="input_estimated_resources"></a> [estimated\_resources](#input\_estimated\_resources) | Estimated number of workloads (pods, nodes, and services) used to size the VPC and subnet CIDR blocks automatically. | `number` | `200` | no |
| <a name="input_excluded_availability_zone_ids"></a> [excluded\_availability\_zone\_ids](#input\_excluded\_availability\_zone\_ids) | Zone IDs (e.g. "use1-az3") never used for automatic AZ selection. Use IDs, not names: names map to different physical zones in each account, IDs do not. Example: EKS does not support use1-az3 in us-east-1. | `list(string)` | `[]` | no |
| <a name="input_map_public_ip_on_launch"></a> [map\_public\_ip\_on\_launch](#input\_map\_public\_ip\_on\_launch) | Whether instances launched in public subnets automatically receive a public IPv4 address. | `bool` | `false` | no |
| <a name="input_private_subnet_cidrs"></a> [private\_subnet\_cidrs](#input\_private\_subnet\_cidrs) | Optional list of explicit IPv4 CIDR blocks for private subnets. Derived automatically when empty. | `list(string)` | `[]` | no |
| <a name="input_private_subnet_count"></a> [private\_subnet\_count](#input\_private\_subnet\_count) | Number of private subnets to provision across availability zones. | `number` | `2` | no |
| <a name="input_project"></a> [project](#input\_project) | Optional project name prefix applied to resource Name tags and default tags. | `string` | `"inference"` | no |
| <a name="input_public_subnet_cidrs"></a> [public\_subnet\_cidrs](#input\_public\_subnet\_cidrs) | Optional list of explicit IPv4 CIDR blocks for public subnets. Derived automatically when empty. | `list(string)` | `[]` | no |
| <a name="input_public_subnet_count"></a> [public\_subnet\_count](#input\_public\_subnet\_count) | Number of public subnets to provision across availability zones. | `number` | `2` | no |
| <a name="input_single_nat_gateway"></a> [single\_nat\_gateway](#input\_single\_nat\_gateway) | Whether to share a single NAT gateway across all private subnets instead of distributing across zones. | `bool` | `false` | no |
| <a name="input_vpc_cidr"></a> [vpc\_cidr](#input\_vpc\_cidr) | Optional explicit IPv4 CIDR block for the VPC. Derived automatically from estimated\_resources when null. | `string` | `null` | no |
| <a name="input_vpc_endpoint_allowed_cidr_blocks"></a> [vpc\_endpoint\_allowed\_cidr\_blocks](#input\_vpc\_endpoint\_allowed\_cidr\_blocks) | IPv4 CIDR blocks allowed to access interface VPC endpoints over TCP port 443. Defaults to [vpc\_cidr]. | `list(string)` | `null` | no |
| <a name="input_vpc_endpoints"></a> [vpc\_endpoints](#input\_vpc\_endpoints) | Additional AWS service prefixes or names to provision as VPC endpoints (or the full list when enable\_default\_vpc\_endpoints is false). | `list(string)` | `[]` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_availability_zones"></a> [availability\_zones](#output\_availability\_zones) | Availability zones used by the public and private subnets. |
| <a name="output_default_tags"></a> [default\_tags](#output\_default\_tags) | Resolved default tags applied to module resources. |
| <a name="output_interface_vpc_endpoint_ids"></a> [interface\_vpc\_endpoint\_ids](#output\_interface\_vpc\_endpoint\_ids) | Map of service short names to interface VPC endpoint IDs. |
| <a name="output_interface_vpc_endpoint_service_names"></a> [interface\_vpc\_endpoint\_service\_names](#output\_interface\_vpc\_endpoint\_service\_names) | Map of service short names to full AWS VPC endpoint service names. |
| <a name="output_internet_gateway_id"></a> [internet\_gateway\_id](#output\_internet\_gateway\_id) | ID of the internet gateway. |
| <a name="output_nat_gateway_ids"></a> [nat\_gateway\_ids](#output\_nat\_gateway\_ids) | IDs of the provisioned NAT gateways. |
| <a name="output_private_route_table_ids"></a> [private\_route\_table\_ids](#output\_private\_route\_table\_ids) | IDs of the private route tables. |
| <a name="output_private_subnet_cidrs"></a> [private\_subnet\_cidrs](#output\_private\_subnet\_cidrs) | IPv4 CIDR blocks of the private subnets. |
| <a name="output_private_subnet_ids"></a> [private\_subnet\_ids](#output\_private\_subnet\_ids) | IDs of the private subnets. |
| <a name="output_public_route_table_id"></a> [public\_route\_table\_id](#output\_public\_route\_table\_id) | ID of the public route table. |
| <a name="output_public_subnet_cidrs"></a> [public\_subnet\_cidrs](#output\_public\_subnet\_cidrs) | IPv4 CIDR blocks of the public subnets. |
| <a name="output_public_subnet_ids"></a> [public\_subnet\_ids](#output\_public\_subnet\_ids) | IDs of the public subnets. |
| <a name="output_s3_gateway_vpc_endpoint_id"></a> [s3\_gateway\_vpc\_endpoint\_id](#output\_s3\_gateway\_vpc\_endpoint\_id) | ID of the S3 Gateway VPC endpoint. |
| <a name="output_vpc_cidr"></a> [vpc\_cidr](#output\_vpc\_cidr) | IPv4 CIDR block of the VPC. |
| <a name="output_vpc_endpoint_security_group_id"></a> [vpc\_endpoint\_security\_group\_id](#output\_vpc\_endpoint\_security\_group\_id) | ID of the security group attached to interface VPC endpoints. |
| <a name="output_vpc_id"></a> [vpc\_id](#output\_vpc\_id) | ID of the VPC. |
<!-- END_TF_DOCS -->

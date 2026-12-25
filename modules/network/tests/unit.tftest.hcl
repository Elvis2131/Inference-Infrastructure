mock_provider "aws" {
  override_data {
    target = data.aws_region.current
    values = {
      region = "us-east-1"
    }
  }

  override_data {
    target = data.aws_availability_zones.available
    values = {
      names = ["us-east-1a", "us-east-1b", "us-east-1c"]
    }
  }
}

run "default_friendly_configuration" {
  command = plan

  assert {
    condition     = aws_vpc.this.cidr_block == "10.0.0.0/22"
    error_message = "Default estimated_resources = 200 with 4 subnets should size VPC to 10.0.0.0/22."
  }

  assert {
    condition     = aws_vpc.this.enable_dns_support && aws_vpc.this.enable_dns_hostnames
    error_message = "VPC must enable DNS support and DNS hostnames."
  }

  assert {
    condition     = aws_default_security_group.default.tags["Name"] == "inference-default-sg-restricted"
    error_message = "Default VPC security group must be managed and tagged as restricted."
  }

  assert {
    condition     = aws_vpc.this.tags["Project"] == "inference" && aws_vpc.this.tags["ManagedBy"] == "terraform" && aws_vpc.this.tags["Module"] == "network"
    error_message = "VPC must carry default central tags."
  }

  assert {
    condition     = length(aws_subnet.public) == 2 && length(aws_subnet.private) == 2
    error_message = "Default configuration must create 2 public and 2 private subnets."
  }

  assert {
    condition     = aws_subnet.public[0].cidr_block == "10.0.0.0/24" && aws_subnet.public[1].cidr_block == "10.0.1.0/24"
    error_message = "Default public subnets should receive 10.0.0.0/24 and 10.0.1.0/24."
  }

  assert {
    condition     = aws_subnet.private[0].cidr_block == "10.0.2.0/24" && aws_subnet.private[1].cidr_block == "10.0.3.0/24"
    error_message = "Default private subnets should receive 10.0.2.0/24 and 10.0.3.0/24."
  }

  assert {
    condition     = alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch == false && s.tags["kubernetes.io/role/elb"] == "1"])
    error_message = "Public subnets must disable auto-public IPs and carry kubernetes.io/role/elb."
  }

  assert {
    condition     = alltrue([for s in aws_subnet.private : s.tags["kubernetes.io/role/internal-elb"] == "1"])
    error_message = "Private subnets must carry kubernetes.io/role/internal-elb."
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 2 && length(aws_eip.nat) == 2
    error_message = "Default HA mode should create 2 NAT gateways."
  }

  assert {
    condition     = aws_vpc_endpoint.s3_gateway[0].vpc_endpoint_type == "Gateway" && aws_vpc_endpoint.s3_gateway[0].service_name == "com.amazonaws.us-east-1.s3"
    error_message = "S3 Gateway VPC endpoint must be created by default."
  }

  assert {
    condition = toset(keys(aws_vpc_endpoint.interface)) == toset([
      "ecr.api",
      "ecr.dkr",
      "eks",
      "eks-auth",
      "ec2",
      "sts",
      "ssm",
      "ssmmessages",
      "ec2messages"
    ])
    error_message = "Default vpc_endpoints must cover the private-network EKS service set."
  }

  assert {
    condition = alltrue([
      for ep in values(aws_vpc_endpoint.interface) :
      ep.vpc_endpoint_type == "Interface" && ep.private_dns_enabled == true
    ])
    error_message = "All interface endpoints must enable private DNS."
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].from_port == 443 &&
      aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].to_port == 443 &&
      aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].ip_protocol == "tcp" &&
      aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].cidr_ipv4 == "10.0.0.0/22"
    )
    error_message = "Endpoint security group must restrict TCP 443 ingress to the derived VPC CIDR."
  }
}

run "capacity_sizing_small_and_large" {
  command = plan

  variables {
    estimated_resources = 25
  }

  assert {
    condition     = aws_vpc.this.cidr_block == "10.0.0.0/24" && aws_subnet.private[0].cidr_block == "10.0.0.128/26"
    error_message = "Small workload (25) should size VPC to /24 with /26 subnets."
  }
}

run "capacity_sizing_large_workload" {
  command = plan

  variables {
    estimated_resources = 1000
  }

  assert {
    condition     = aws_vpc.this.cidr_block == "10.0.0.0/20" && aws_subnet.private[0].cidr_block == "10.0.8.0/22"
    error_message = "Large workload (1000) should size VPC to /20 with /22 subnets."
  }
}

run "custom_subnet_counts_and_endpoints_apply" {
  command = apply

  variables {
    project                      = "inference-scale"
    estimated_resources          = 300
    public_subnet_count          = 2
    private_subnet_count         = 3
    enable_default_vpc_endpoints = false
    vpc_endpoints                = ["s3", "ecr", "sts"]
    additional_tags = [
      { Owner = "ml-platform" },
      { CostCenter = "ai-101" }
    ]
  }

  assert {
    condition     = length(output.public_subnet_ids) == 2 && length(output.private_subnet_ids) == 3
    error_message = "Module must create 2 public and 3 private subnets."
  }

  assert {
    condition     = length(output.availability_zones) == 3
    error_message = "Module must spread 3 private subnets across 3 availability zones."
  }

  assert {
    condition     = length(output.nat_gateway_ids) == 2 && length(aws_route.private_nat) == 3
    error_message = "Unequal subnet counts must create min(public, private) NAT gateways and route all 3 private tables."
  }

  assert {
    condition     = aws_route.private_nat[2].nat_gateway_id == aws_route.private_nat[0].nat_gateway_id
    error_message = "Third private route table must wrap modulo across available NAT gateways."
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.interface)) == toset(["ecr.api", "ecr.dkr", "sts"])
    error_message = "Custom vpc_endpoints must support alias expansion plus extra AWS services."
  }

  assert {
    condition     = aws_vpc.this.tags["Owner"] == "ml-platform" && aws_vpc.this.tags["CostCenter"] == "ai-101" && output.default_tags["Project"] == "inference-scale"
    error_message = "additional_tags list must append to central default tags."
  }

  assert {
    condition     = length(aws_default_security_group.default.ingress) == 0 && length(aws_default_security_group.default.egress) == 0
    error_message = "Default VPC security group must restrict all ingress and egress traffic."
  }
}

run "append_extra_vpc_endpoints_to_defaults" {
  command = plan

  variables {
    vpc_endpoints = ["bedrock", "com.amazonaws.us-east-1.kms"]
  }

  assert {
    condition = toset(keys(aws_vpc_endpoint.interface)) == toset([
      "ecr.api",
      "ecr.dkr",
      "eks",
      "eks-auth",
      "ec2",
      "sts",
      "ssm",
      "ssmmessages",
      "ec2messages",
      "bedrock",
      "bedrock-runtime",
      "kms"
    ])
    error_message = "vpc_endpoints must append to default endpoints when enable_default_vpc_endpoints is true."
  }

  assert {
    condition     = length(aws_vpc_endpoint.s3_gateway) == 1
    error_message = "Default S3 Gateway VPC endpoint must remain enabled."
  }
}

run "disable_all_vpc_endpoints_and_nat" {
  command = plan

  variables {
    enable_default_vpc_endpoints = false
    vpc_endpoints                = []
    enable_nat_gateway           = false
  }

  assert {
    condition     = length(aws_vpc_endpoint.s3_gateway) == 0 && length(aws_vpc_endpoint.interface) == 0 && length(aws_security_group.vpc_endpoints) == 0
    error_message = "Empty vpc_endpoints with defaults disabled must omit all VPC endpoints and endpoint security groups."
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 0 && length(aws_route.private_nat) == 0
    error_message = "Disabling NAT gateway must omit NAT resources."
  }
}

run "explicit_cidr_overrides_apply" {
  command = apply

  variables {
    vpc_cidr             = "172.16.0.0/16"
    availability_zones   = ["us-west-2a", "us-west-2b"]
    public_subnet_cidrs  = ["172.16.1.0/24", "172.16.2.0/24"]
    private_subnet_cidrs = ["172.16.10.0/24", "172.16.20.0/24"]
    single_nat_gateway   = true
  }

  assert {
    condition     = output.vpc_cidr == "172.16.0.0/16" && length(output.nat_gateway_ids) == 1
    error_message = "Explicit CIDR overrides and single_nat_gateway must be honored."
  }

  assert {
    condition     = aws_route.private_nat[0].nat_gateway_id == aws_route.private_nat[1].nat_gateway_id
    error_message = "Both private route tables must share the single NAT gateway."
  }
}

run "exclude_availability_zones_by_id" {
  command = plan

  variables {
    excluded_availability_zone_ids = ["use1-az3"]
  }

  assert {
    condition     = data.aws_availability_zones.available[0].exclude_zone_ids == toset(["use1-az3"])
    error_message = "Excluded zones must be filtered by zone ID, which is the same in every account."
  }
}

run "reject_zone_name_as_excluded_zone_id" {
  command = plan

  variables {
    excluded_availability_zone_ids = ["us-east-1e"]
  }

  expect_failures = [var.excluded_availability_zone_ids]
}

run "reject_invalid_project" {
  command = plan

  variables {
    project = "Bad--Project"
  }

  expect_failures = [var.project]
}

run "reject_zero_estimated_resources" {
  command = plan

  variables {
    estimated_resources = 0
  }

  expect_failures = [var.estimated_resources]
}

run "reject_fractional_estimated_resources" {
  command = plan

  variables {
    estimated_resources = 10.5
  }

  expect_failures = [var.estimated_resources]
}

run "reject_invalid_public_subnet_count" {
  command = plan

  variables {
    public_subnet_count = 0
  }

  expect_failures = [var.public_subnet_count]
}

run "reject_excessive_private_subnet_count" {
  command = plan

  variables {
    private_subnet_count = 7
  }

  expect_failures = [var.private_subnet_count]
}

run "reject_duplicate_vpc_endpoints" {
  command = plan

  variables {
    vpc_endpoints = ["s3", "s3"]
  }

  expect_failures = [var.vpc_endpoints]
}

run "reject_invalid_vpc_endpoint_format" {
  command = plan

  variables {
    vpc_endpoints = ["ECR"]
  }

  expect_failures = [var.vpc_endpoints]
}

run "reject_empty_additional_tag_map" {
  command = plan

  variables {
    additional_tags = [{}]
  }

  expect_failures = [var.additional_tags]
}

run "reject_reserved_aws_prefix_in_additional_tags" {
  command = plan

  variables {
    additional_tags = [{ "aws:cloudformation:stack" = "test" }]
  }

  expect_failures = [var.additional_tags]
}

run "reject_name_override_in_additional_tags" {
  command = plan

  variables {
    additional_tags = [{ Name = "custom" }]
  }

  expect_failures = [var.additional_tags]
}

run "reject_cross_region_availability_zones" {
  command = plan

  variables {
    availability_zones = ["us-east-1a", "us-west-2b"]
  }

  expect_failures = [var.availability_zones]
}

run "reject_unroutable_vpc_cidr" {
  command = plan

  variables {
    vpc_cidr = "127.0.0.0/16"
  }

  expect_failures = [var.vpc_cidr]
}

run "reject_overlapping_public_subnet_cidrs" {
  command = plan

  variables {
    vpc_cidr            = "10.0.0.0/16"
    public_subnet_cidrs = ["10.0.0.0/24", "10.0.0.128/25"]
  }

  expect_failures = [var.public_subnet_cidrs]
}

run "reject_overlapping_public_and_private_cidrs" {
  command = plan

  variables {
    vpc_cidr             = "10.0.0.0/16"
    public_subnet_cidrs  = ["10.0.1.0/24", "10.0.2.0/24"]
    private_subnet_cidrs = ["10.0.2.0/24", "10.0.3.0/24"]
  }

  expect_failures = [aws_vpc.this]
}

run "reject_public_cidr_count_mismatch" {
  command = plan

  variables {
    vpc_cidr            = "10.0.0.0/16"
    public_subnet_count = 3
    public_subnet_cidrs = ["10.0.1.0/24", "10.0.2.0/24"]
  }

  expect_failures = [aws_subnet.public]
}

run "reject_private_cidr_outside_vpc" {
  command = plan

  variables {
    vpc_cidr             = "10.0.0.0/16"
    private_subnet_cidrs = ["192.168.1.0/24", "192.168.2.0/24"]
  }

  expect_failures = [aws_subnet.private]
}

run "s3_gateway_only_when_nat_provides_egress" {
  command = plan

  variables {
    enable_default_vpc_endpoints = false
    vpc_endpoints                = ["s3"]
  }

  assert {
    condition     = length(aws_vpc_endpoint.s3_gateway) == 1 && length(aws_vpc_endpoint.interface) == 0
    error_message = "vpc_endpoints = [\"s3\"] without the defaults must create only the S3 gateway endpoint."
  }

  assert {
    condition     = length(aws_security_group.vpc_endpoints) == 0
    error_message = "No endpoint security group may be created when there are no interface endpoints."
  }
}

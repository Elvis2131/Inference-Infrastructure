locals {
  # What the EKS cluster uses today, kept private so it does not depend on NAT: image pulls (ecr + s3), node
  # bootstrap (eks, ec2), pod IAM (sts for IRSA, eks-auth for Pod Identity) and SSM (parameter lookups plus Session
  # Manager access to the bastion host: ssm, ssmmessages, ec2messages).
  # Not included until something in the cluster calls them: logs (no in-cluster log shipper yet),
  # elasticloadbalancing and autoscaling (no load balancer controller or cluster autoscaler yet). Add them through
  # vpc_endpoints when that changes.
  default_vpc_endpoint_services = [
    "s3",
    "ecr",
    "eks",
    "eks-auth",
    "ec2",
    "sts",
    "ssm",
  ]
  aws_service_name_prefix = "com.amazonaws.${data.aws_region.current.region}."

  requested_vpc_endpoint_services = toset(concat(
    var.enable_default_vpc_endpoints ? local.default_vpc_endpoint_services : [],
    [
      for ep in var.vpc_endpoints :
      trimprefix(ep, local.aws_service_name_prefix)
    ]
  ))

  enable_s3_gateway_vpc_endpoint = contains(local.requested_vpc_endpoint_services, "s3")

  vpc_endpoint_service_aliases = {
    ecr     = ["ecr.api", "ecr.dkr"]
    eks     = ["eks"]
    bedrock = ["bedrock", "bedrock-runtime"]
    ssm     = ["ssm", "ssmmessages", "ec2messages"]
  }

  interface_vpc_endpoint_services = toset(flatten([
    for ep in local.requested_vpc_endpoint_services :
    ep == "s3" ? [] : lookup(local.vpc_endpoint_service_aliases, ep, [ep])
  ]))

  vpc_endpoint_allowed_cidrs = var.vpc_endpoint_allowed_cidr_blocks != null ? var.vpc_endpoint_allowed_cidr_blocks : [local.vpc_cidr]
}

resource "aws_security_group" "vpc_endpoints" {
  count = length(local.interface_vpc_endpoint_services) > 0 ? 1 : 0

  name_prefix = "${var.project}-vpc-endpoints-"
  description = "Allow HTTPS ingress to AWS interface VPC endpoints."
  vpc_id      = aws_vpc.this.id

  tags = merge(
    local.default_tags,
    {
      Name = "${var.project}-vpc-endpoints-sg"
    }
  )
}

resource "aws_vpc_security_group_ingress_rule" "vpc_endpoints_https" {
  count = length(local.interface_vpc_endpoint_services) > 0 ? length(local.vpc_endpoint_allowed_cidrs) : 0

  security_group_id = aws_security_group.vpc_endpoints[0].id
  description       = "Allow HTTPS from ${local.vpc_endpoint_allowed_cidrs[count.index]}"
  cidr_ipv4         = local.vpc_endpoint_allowed_cidrs[count.index]
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = local.default_tags
}

resource "aws_vpc_security_group_egress_rule" "vpc_endpoints_vpc" {
  count = length(local.interface_vpc_endpoint_services) > 0 ? 1 : 0

  security_group_id = aws_security_group.vpc_endpoints[0].id
  description       = "Allow egress within VPC"
  cidr_ipv4         = local.vpc_cidr
  ip_protocol       = "-1"

  tags = local.default_tags
}

resource "aws_vpc_endpoint" "s3_gateway" {
  count = local.enable_s3_gateway_vpc_endpoint ? 1 : 0

  vpc_id            = aws_vpc.this.id
  service_name      = "${local.aws_service_name_prefix}s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = aws_route_table.private[*].id

  tags = merge(
    local.default_tags,
    {
      Name       = "${var.project}-s3-gateway-vpce"
      AwsService = "s3"
    }
  )
}

resource "aws_vpc_endpoint" "interface" {
  for_each = local.interface_vpc_endpoint_services

  vpc_id              = aws_vpc.this.id
  service_name        = "${local.aws_service_name_prefix}${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.private[*].id
  security_group_ids  = [aws_security_group.vpc_endpoints[0].id]
  private_dns_enabled = true

  tags = merge(
    local.default_tags,
    {
      Name       = "${var.project}-${replace(each.key, ".", "-")}-vpce"
      AwsService = each.key
    }
  )
}

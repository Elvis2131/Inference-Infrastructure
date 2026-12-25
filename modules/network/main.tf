data "aws_region" "current" {}

data "aws_availability_zones" "available" {
  count = length(var.availability_zones) == 0 ? 1 : 0
  state = "available"

  # Zone IDs are the same in every account; zone names (letters) are mapped per account.
  exclude_zone_ids = var.excluded_availability_zone_ids

  # Allowlist zone names so the result set cannot silently grow when AWS adds an AZ (CKV_AWS_394).
  filter {
    name   = "zone-name"
    values = [for suffix in var.allowed_availability_zone_suffixes : "${data.aws_region.current.region}${suffix}"]
  }

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  requested_availability_zone_count = max(var.public_subnet_count, var.private_subnet_count)
  availability_zones = length(var.availability_zones) > 0 ? var.availability_zones : slice(
    data.aws_availability_zones.available[0].names,
    0,
    min(local.requested_availability_zone_count, length(data.aws_availability_zones.available[0].names))
  )

  total_vpc_subnets = var.public_subnet_count + var.private_subnet_count
  subnet_newbits    = ceil(log(local.total_vpc_subnets, 2))
  ips_per_subnet    = ceil((var.estimated_resources * 2) / var.private_subnet_count) + 5
  host_bits         = min(12, max(6, ceil(log(local.ips_per_subnet, 2))))
  subnet_prefix     = 32 - local.host_bits
  vpc_prefix        = max(16, local.subnet_prefix - local.subnet_newbits)

  vpc_cidr = var.vpc_cidr != null ? var.vpc_cidr : "10.0.0.0/${local.vpc_prefix}"

  public_subnet_cidrs = length(var.public_subnet_cidrs) > 0 ? var.public_subnet_cidrs : [
    for i in range(var.public_subnet_count) :
    cidrsubnet(local.vpc_cidr, local.subnet_newbits, i)
  ]

  private_subnet_cidrs = length(var.private_subnet_cidrs) > 0 ? var.private_subnet_cidrs : [
    for i in range(var.private_subnet_count) :
    cidrsubnet(local.vpc_cidr, local.subnet_newbits, var.public_subnet_count + i)
  ]

  default_tags = merge(
    {
      Project   = var.project
      ManagedBy = "terraform"
      Module    = "network"
    },
    var.additional_tags...
  )

  nat_gateway_count = var.enable_nat_gateway ? (var.single_nat_gateway ? 1 : min(var.public_subnet_count, var.private_subnet_count)) : 0
}

resource "aws_vpc" "this" {
  cidr_block           = local.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(
    local.default_tags,
    {
      Name = "${var.project}-vpc"
    }
  )

  lifecycle {
    precondition {
      condition = (
        length(var.public_subnet_cidrs) > 0 && length(var.private_subnet_cidrs) > 0 ? true :
        tonumber(split("/", local.vpc_cidr)[1]) + local.subnet_newbits <= 28
      )
      error_message = "vpc_cidr is too small to derive the requested number of valid AWS subnets (/28 minimum)."
    }

    precondition {
      condition = length(var.public_subnet_cidrs) == 0 || length(var.private_subnet_cidrs) == 0 || alltrue(flatten([
        for pub in var.public_subnet_cidrs : [
          for priv in var.private_subnet_cidrs : (
            cidrhost("${split("/", pub)[0]}/${min(tonumber(split("/", pub)[1]), tonumber(split("/", priv)[1]))}", 0) !=
            cidrhost("${split("/", priv)[0]}/${min(tonumber(split("/", pub)[1]), tonumber(split("/", priv)[1]))}", 0)
          )
        ]
      ]))
      error_message = "public_subnet_cidrs and private_subnet_cidrs must not overlap."
    }
  }
}

resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.this.id

  tags = merge(
    local.default_tags,
    {
      Name = "${var.project}-default-sg-restricted"
    }
  )
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(
    local.default_tags,
    {
      Name = "${var.project}-igw"
    }
  )
}

resource "aws_subnet" "public" {
  count = var.public_subnet_count

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.public_subnet_cidrs[count.index]
  availability_zone       = local.availability_zones[count.index % length(local.availability_zones)]
  map_public_ip_on_launch = var.map_public_ip_on_launch

  tags = merge(
    local.default_tags,
    {
      Name                     = "${var.project}-public-${count.index + 1}-${local.availability_zones[count.index % length(local.availability_zones)]}"
      SubnetTier               = "public"
      "kubernetes.io/role/elb" = "1"
    }
  )

  lifecycle {
    precondition {
      condition     = length(var.public_subnet_cidrs) == 0 || length(var.public_subnet_cidrs) == var.public_subnet_count
      error_message = "public_subnet_cidrs length must match public_subnet_count when explicitly provided."
    }

    precondition {
      condition = length(var.public_subnet_cidrs) == 0 || alltrue([
        for c in var.public_subnet_cidrs :
        tonumber(split("/", c)[1]) >= tonumber(split("/", local.vpc_cidr)[1]) &&
        cidrhost("${split("/", c)[0]}/${split("/", local.vpc_cidr)[1]}", 0) == split("/", local.vpc_cidr)[0]
      ])
      error_message = "All public_subnet_cidrs must fall within the VPC CIDR block."
    }
  }
}

resource "aws_subnet" "private" {
  count = var.private_subnet_count

  vpc_id            = aws_vpc.this.id
  cidr_block        = local.private_subnet_cidrs[count.index]
  availability_zone = local.availability_zones[count.index % length(local.availability_zones)]

  tags = merge(
    local.default_tags,
    {
      Name                              = "${var.project}-private-${count.index + 1}-${local.availability_zones[count.index % length(local.availability_zones)]}"
      SubnetTier                        = "private"
      "kubernetes.io/role/internal-elb" = "1"
    }
  )

  lifecycle {
    precondition {
      condition     = length(var.private_subnet_cidrs) == 0 || length(var.private_subnet_cidrs) == var.private_subnet_count
      error_message = "private_subnet_cidrs length must match private_subnet_count when explicitly provided."
    }

    precondition {
      condition = length(var.private_subnet_cidrs) == 0 || alltrue([
        for c in var.private_subnet_cidrs :
        tonumber(split("/", c)[1]) >= tonumber(split("/", local.vpc_cidr)[1]) &&
        cidrhost("${split("/", c)[0]}/${split("/", local.vpc_cidr)[1]}", 0) == split("/", local.vpc_cidr)[0]
      ])
      error_message = "All private_subnet_cidrs must fall within the VPC CIDR block."
    }
  }
}

resource "aws_eip" "nat" {
  count  = local.nat_gateway_count
  domain = "vpc"

  tags = merge(
    local.default_tags,
    {
      Name = "${var.project}-nat-eip-${count.index + 1}"
    }
  )
}

resource "aws_nat_gateway" "this" {
  count = local.nat_gateway_count

  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = merge(
    local.default_tags,
    {
      Name = "${var.project}-nat-${count.index + 1}"
    }
  )

  depends_on = [aws_internet_gateway.this]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(
    local.default_tags,
    {
      Name       = "${var.project}-public-rt"
      SubnetTier = "public"
    }
  )
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  count = var.public_subnet_count

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  count  = var.private_subnet_count
  vpc_id = aws_vpc.this.id

  tags = merge(
    local.default_tags,
    {
      Name       = "${var.project}-private-rt-${count.index + 1}"
      SubnetTier = "private"
    }
  )
}

resource "aws_route" "private_nat" {
  count = var.enable_nat_gateway ? var.private_subnet_count : 0

  route_table_id         = aws_route_table.private[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[var.single_nat_gateway ? 0 : (count.index % local.nat_gateway_count)].id
}

resource "aws_route_table_association" "private" {
  count = var.private_subnet_count

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

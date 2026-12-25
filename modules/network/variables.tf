variable "project" {
  description = "Optional project name prefix applied to resource Name tags and default tags."
  type        = string
  default     = "inference"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$", var.project)) && !can(regex("--", var.project))
    error_message = "project must be 3-64 lowercase alphanumeric characters or single hyphens, starting and ending with an alphanumeric character."
  }
}

variable "estimated_resources" {
  description = "Estimated number of workloads (pods, nodes, and services) used to size the VPC and subnet CIDR blocks automatically."
  type        = number
  default     = 200
  nullable    = false

  validation {
    condition     = floor(var.estimated_resources) == var.estimated_resources && var.estimated_resources >= 1 && var.estimated_resources <= 16000
    error_message = "estimated_resources must be a whole number between 1 and 16000."
  }
}

variable "public_subnet_count" {
  description = "Number of public subnets to provision across availability zones."
  type        = number
  default     = 2
  nullable    = false

  validation {
    condition     = floor(var.public_subnet_count) == var.public_subnet_count && var.public_subnet_count >= 1 && var.public_subnet_count <= 6
    error_message = "public_subnet_count must be a whole number between 1 and 6."
  }
}

variable "private_subnet_count" {
  description = "Number of private subnets to provision across availability zones."
  type        = number
  default     = 2
  nullable    = false

  validation {
    condition     = floor(var.private_subnet_count) == var.private_subnet_count && var.private_subnet_count >= 1 && var.private_subnet_count <= 6
    error_message = "private_subnet_count must be a whole number between 1 and 6."
  }
}

variable "enable_default_vpc_endpoints" {
  description = "Whether to create the default AWS VPC endpoints for a private-network EKS cluster (s3, ecr, eks, eks-auth, ec2, sts, ssm incl. ssmmessages/ec2messages). Needed when nodes have no NAT; with NAT they keep AWS API traffic private and off the NAT gateway."
  type        = bool
  default     = true
  nullable    = false
}

variable "vpc_endpoints" {
  description = "Additional AWS service prefixes or names to provision as VPC endpoints (or the full list when enable_default_vpc_endpoints is false)."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = (
      length(toset(var.vpc_endpoints)) == length(var.vpc_endpoints) &&
      alltrue([for ep in var.vpc_endpoints : can(regex("^[a-z0-9-]+(\\.[a-z0-9-]+)*$", ep))])
    )
    error_message = "vpc_endpoints must contain distinct, lowercase AWS endpoint service prefixes or names without whitespace."
  }
}

variable "additional_tags" {
  description = "List of tag maps appended to the module's central default tags."
  type        = list(map(string))
  default     = []
  nullable    = false

  validation {
    condition = alltrue([
      for tag_map in var.additional_tags :
      length(tag_map) > 0 && alltrue([
        for k, v in tag_map :
        trimspace(k) != "" &&
        !startswith(lower(k), "aws:") &&
        k != "Name" &&
        length(k) <= 128 &&
        length(v) <= 256
      ])
    ])
    error_message = "additional_tags must contain non-empty maps with valid AWS tag keys (max 128 chars, not 'Name' or 'aws:*') and values (max 256 chars)."
  }
}

variable "availability_zones" {
  description = "Optional list of availability zones. Defaults to available zones in the active region."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = (
      length(var.availability_zones) == 0 ||
      (
        length(toset(var.availability_zones)) == length(var.availability_zones) &&
        alltrue([for az in var.availability_zones : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+[a-z]$", az))]) &&
        length(toset([for az in var.availability_zones : substr(az, 0, length(az) - 1)])) == 1
      )
    )
    error_message = "availability_zones must be empty or contain distinct valid AWS availability zones within the same region."
  }
}

variable "allowed_availability_zone_suffixes" {
  description = "Zone-name suffixes (e.g. \"a\" for us-east-1a) eligible for automatic AZ selection when availability_zones is empty. Pins the zone set so newly launched AZs are never picked up implicitly."
  type        = list(string)
  default     = ["a", "b", "c", "d", "e", "f"]
  nullable    = false

  validation {
    condition = (
      length(var.allowed_availability_zone_suffixes) > 0 &&
      length(toset(var.allowed_availability_zone_suffixes)) == length(var.allowed_availability_zone_suffixes) &&
      alltrue([for s in var.allowed_availability_zone_suffixes : can(regex("^[a-z]$", s))])
    )
    error_message = "allowed_availability_zone_suffixes must be a non-empty list of distinct single lowercase letters."
  }
}

variable "excluded_availability_zone_ids" {
  description = "Zone IDs (e.g. \"use1-az3\") never used for automatic AZ selection. Use IDs, not names: names map to different physical zones in each account, IDs do not. Example: EKS does not support use1-az3 in us-east-1."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for id in var.excluded_availability_zone_ids : can(regex("^[a-z]+[0-9]+-az[0-9]+$", id))])
    error_message = "excluded_availability_zone_ids must contain zone IDs such as use1-az3."
  }
}

variable "vpc_cidr" {
  description = "Optional explicit IPv4 CIDR block for the VPC. Derived automatically from estimated_resources when null."
  type        = string
  default     = null

  validation {
    condition = (
      var.vpc_cidr == null ||
      (
        can(cidrnetmask(var.vpc_cidr)) &&
        try(cidrhost(var.vpc_cidr, 0) == split("/", var.vpc_cidr)[0], false) &&
        try(tonumber(split("/", var.vpc_cidr)[1]) >= 16 && tonumber(split("/", var.vpc_cidr)[1]) <= 24, false) &&
        !startswith(var.vpc_cidr, "0.") &&
        !startswith(var.vpc_cidr, "127.") &&
        !startswith(var.vpc_cidr, "169.254.")
      )
    )
    error_message = "vpc_cidr must be null or a canonical routable IPv4 CIDR block with prefix length between /16 and /24."
  }
}

variable "public_subnet_cidrs" {
  description = "Optional list of explicit IPv4 CIDR blocks for public subnets. Derived automatically when empty."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = (
      length(var.public_subnet_cidrs) == 0 ||
      (
        length(toset(var.public_subnet_cidrs)) == length(var.public_subnet_cidrs) &&
        alltrue([
          for c in var.public_subnet_cidrs :
          can(cidrnetmask(c)) &&
          try(cidrhost(c, 0) == split("/", c)[0], false) &&
          try(tonumber(split("/", c)[1]) >= 16 && tonumber(split("/", c)[1]) <= 28, false)
        ]) &&
        alltrue(flatten([
          for i, a in var.public_subnet_cidrs : [
            for j, b in var.public_subnet_cidrs :
            i >= j || (
              cidrhost("${split("/", a)[0]}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0) !=
              cidrhost("${split("/", b)[0]}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0)
            )
          ]
        ]))
      )
    )
    error_message = "public_subnet_cidrs must be empty or contain distinct, non-overlapping canonical IPv4 CIDR blocks with prefix lengths between /16 and /28."
  }
}

variable "private_subnet_cidrs" {
  description = "Optional list of explicit IPv4 CIDR blocks for private subnets. Derived automatically when empty."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = (
      length(var.private_subnet_cidrs) == 0 ||
      (
        length(toset(var.private_subnet_cidrs)) == length(var.private_subnet_cidrs) &&
        alltrue([
          for c in var.private_subnet_cidrs :
          can(cidrnetmask(c)) &&
          try(cidrhost(c, 0) == split("/", c)[0], false) &&
          try(tonumber(split("/", c)[1]) >= 16 && tonumber(split("/", c)[1]) <= 28, false)
        ]) &&
        alltrue(flatten([
          for i, a in var.private_subnet_cidrs : [
            for j, b in var.private_subnet_cidrs :
            i >= j || (
              cidrhost("${split("/", a)[0]}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0) !=
              cidrhost("${split("/", b)[0]}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0)
            )
          ]
        ]))
      )
    )
    error_message = "private_subnet_cidrs must be empty or contain distinct, non-overlapping canonical IPv4 CIDR blocks with prefix lengths between /16 and /28."
  }
}

variable "enable_nat_gateway" {
  description = "Whether to provision NAT gateways for outbound internet access from private subnets."
  type        = bool
  default     = true
  nullable    = false
}

variable "single_nat_gateway" {
  description = "Whether to share a single NAT gateway across all private subnets instead of distributing across zones."
  type        = bool
  default     = false
  nullable    = false
}

variable "map_public_ip_on_launch" {
  description = "Whether instances launched in public subnets automatically receive a public IPv4 address."
  type        = bool
  default     = false
  nullable    = false
}

variable "vpc_endpoint_allowed_cidr_blocks" {
  description = "IPv4 CIDR blocks allowed to access interface VPC endpoints over TCP port 443. Defaults to [vpc_cidr]."
  type        = list(string)
  default     = null

  validation {
    condition = (
      var.vpc_endpoint_allowed_cidr_blocks == null ||
      (
        length(var.vpc_endpoint_allowed_cidr_blocks) > 0 &&
        length(toset(var.vpc_endpoint_allowed_cidr_blocks)) == length(var.vpc_endpoint_allowed_cidr_blocks) &&
        alltrue([
          for c in var.vpc_endpoint_allowed_cidr_blocks :
          can(cidrnetmask(c)) &&
          try(cidrhost(c, 0) == split("/", c)[0], false)
        ])
      )
    )
    error_message = "vpc_endpoint_allowed_cidr_blocks must be null or a non-empty list of distinct canonical IPv4 CIDR blocks."
  }
}

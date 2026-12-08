variable "aws_region" {
  description = "AWS region for the dev inference environment."
  type        = string
  default     = "eu-north-1"
}

variable "project" {
  description = "Project name prefix for environment resources."
  type        = string
  default     = "inference-dev"
}

variable "environment" {
  description = "Deployment environment name applied via provider default tags."
  type        = string
  default     = "dev"
}

variable "estimated_resources" {
  description = "Estimated number of workloads used to size VPC and subnet CIDRs."
  type        = number
  default     = 200
}

variable "public_subnet_count" {
  description = "Number of public subnets to provision."
  type        = number
  default     = 2
}

variable "private_subnet_count" {
  description = "Number of private subnets to provision."
  type        = number
  default     = 2
}

variable "enable_default_vpc_endpoints" {
  description = "Whether to enable the default AWS VPC endpoints required for a private-network EKS cluster (s3, ecr, eks, eks-auth, ec2, sts, logs, elasticloadbalancing, autoscaling, ssm incl. ssmmessages/ec2messages)."
  type        = bool
  default     = true
}

variable "vpc_endpoints" {
  description = "Additional AWS service prefixes or names to provision as VPC endpoints."
  type        = list(string)
  default     = []
}

variable "single_nat_gateway" {
  description = "Use a single NAT gateway in dev to reduce cost."
  type        = bool
  default     = true
}

variable "additional_tags" {
  description = "List of tag maps appended to the central default tags."
  type        = list(map(string))
  default     = []
}

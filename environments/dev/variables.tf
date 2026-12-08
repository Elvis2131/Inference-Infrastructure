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

variable "kubernetes_version" {
  description = "Kubernetes minor version for the EKS cluster."
  type        = string
  default     = "1.37"
}

variable "eks_node_groups" {
  description = "EKS managed node groups (t-shirt sized). See modules/eks README for the size table and schedule format."
  type = map(object({
    type          = string
    size          = string
    capacity_type = optional(string, "ON_DEMAND")
    min           = number
    max           = number
    desired       = number
    disk_size_gb  = optional(number)
    labels        = optional(map(string), {})
    schedule = optional(object({
      timezone   = string
      scale_up   = object({ cron = string, desired = number })
      scale_down = object({ cron = string, desired = number })
    }))
  }))
  default = {
    system = {
      type    = "cpu"
      size    = "small"
      min     = 2
      max     = 3
      desired = 2
    }
    gpu = {
      type          = "gpu"
      size          = "small"
      capacity_type = "SPOT"
      min           = 0
      max           = 2
      desired       = 0
      schedule = {
        timezone   = "Europe/Stockholm"
        scale_up   = { cron = "0 8 * * 1-5", desired = 1 }
        scale_down = { cron = "0 19 * * 1-5", desired = 0 }
      }
    }
  }
}

variable "enable_bastion_host" {
  description = "Create the SSM-only bastion host whose instance role is the cluster administrator."
  type        = bool
  default     = true
}

variable "eks_admin_principal_arns" {
  description = "Additional IAM role/user ARNs granted cluster-admin. Required when enable_bastion_host is false."
  type        = list(string)
  default     = []
}

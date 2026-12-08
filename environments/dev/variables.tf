################################################################################
# Shared
################################################################################

variable "aws_region" {
  description = "AWS region for the dev inference environment."
  type        = string
  default     = "eu-north-1"
}

variable "project" {
  description = "Project name used as the resource name prefix and the EKS cluster name."
  type        = string
  default     = "inference-dev"
}

variable "environment" {
  description = "Environment name applied as the Environment tag through provider default tags."
  type        = string
  default     = "dev"
}

variable "additional_tags" {
  description = "Tag maps appended to the default tags of every module."
  type        = list(map(string))
  default     = []
}

################################################################################
# Network (module.network)
################################################################################

# --- Sizing and addressing ---

variable "network_estimated_resources" {
  description = "Estimated number of workloads (pods, nodes, services) used to size the VPC and subnet CIDRs."
  type        = number
  default     = 200
}

variable "network_vpc_cidr" {
  description = "Explicit IPv4 CIDR for the VPC. null derives it from network_estimated_resources."
  type        = string
  default     = null
}

variable "network_public_subnet_count" {
  description = "Number of public subnets."
  type        = number
  default     = 2
}

variable "network_private_subnet_count" {
  description = "Number of private subnets."
  type        = number
  default     = 2
}

variable "network_public_subnet_cidrs" {
  description = "Explicit IPv4 CIDRs for the public subnets. Empty derives them automatically."
  type        = list(string)
  default     = []
}

variable "network_private_subnet_cidrs" {
  description = "Explicit IPv4 CIDRs for the private subnets. Empty derives them automatically."
  type        = list(string)
  default     = []
}

# --- Availability zones ---

variable "network_availability_zones" {
  description = "Explicit availability zones. Empty selects available zones in the region automatically."
  type        = list(string)
  default     = []
}

variable "network_allowed_availability_zone_suffixes" {
  description = "Zone-name suffixes (e.g. \"a\" for eu-north-1a) eligible for automatic AZ selection; pins the zone set so new AZs are never picked up implicitly."
  type        = list(string)
  default     = ["a", "b", "c", "d", "e", "f"]
}

# --- Internet access ---

variable "network_enable_nat_gateway" {
  description = "Create NAT gateways for outbound internet access from private subnets (needed by the bastion host to download tools)."
  type        = bool
  default     = true
}

variable "network_single_nat_gateway" {
  description = "Share one NAT gateway across all private subnets (cheaper, not AZ fault-tolerant)."
  type        = bool
  default     = true
}

variable "network_map_public_ip_on_launch" {
  description = "Give instances launched in public subnets a public IPv4 address automatically."
  type        = bool
  default     = false
}

# --- VPC endpoints ---

variable "network_enable_default_vpc_endpoints" {
  description = "Create the default VPC endpoints for a private-network EKS cluster (s3, ecr, eks, eks-auth, ec2, sts, logs, elasticloadbalancing, autoscaling, ssm incl. ssmmessages/ec2messages)."
  type        = bool
  default     = true
}

variable "network_vpc_endpoints" {
  description = "Additional AWS service prefixes or names to create VPC endpoints for."
  type        = list(string)
  default     = []
}

variable "network_vpc_endpoint_allowed_cidr_blocks" {
  description = "IPv4 CIDRs allowed to reach the interface endpoints on 443. null allows the VPC CIDR."
  type        = list(string)
  default     = null
}

################################################################################
# EKS (module.eks)
################################################################################

variable "eks_kubernetes_version" {
  description = "Kubernetes minor version for the EKS control plane and node groups."
  type        = string
  default     = "1.37"
}

variable "eks_enable_cloudwatch_logs" {
  description = "Ship EKS control plane logs to CloudWatch. Off in dev to avoid ingestion cost; turn on temporarily when debugging."
  type        = bool
  default     = false
}

variable "eks_cluster_log_types" {
  description = "Control plane log types shipped when eks_enable_cloudwatch_logs is true."
  type        = list(string)
  default     = ["api", "audit", "authenticator", "controllerManager", "scheduler"]
}

variable "eks_cluster_log_retention_days" {
  description = "Retention in days for the control plane log group, which only exists while eks_enable_cloudwatch_logs is true."
  type        = number
  default     = 365
}

variable "eks_kms_key_deletion_window_days" {
  description = "Days before the cluster KMS key is deleted after destroy (7-30). Minimum in dev so teardown is quick."
  type        = number
  default     = 7
}

variable "eks_node_groups" {
  description = "Managed node groups (t-shirt sized). See the modules/eks README for the size table and schedule format."
  type = map(object({
    type          = string
    size          = string
    capacity_type = optional(string, "ON_DEMAND")
    min           = number
    max           = number
    desired       = number
    disk_size_gb  = optional(number)
    labels        = optional(map(string), {})
    per_az        = optional(bool, false)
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
      per_az        = true
      min           = 0
      max           = 1
      desired       = 0
      schedule = {
        timezone   = "Europe/Stockholm"
        scale_up   = { cron = "0 8 * * 1-5", desired = 1 }
        scale_down = { cron = "0 19 * * 1-5", desired = 0 }
      }
    }
  }
}

variable "eks_enable_bastion_host" {
  description = "Create the SSM-only bastion host; its instance role is the cluster administrator."
  type        = bool
  default     = true
}

variable "eks_bastion_instance_size" {
  description = "Bastion host size: small (t4g.small) or medium (t4g.medium)."
  type        = string
  default     = "small"
}

variable "eks_bastion_helm_version" {
  description = "Helm release installed on the bastion host."
  type        = string
  default     = "v4.3.3"
}

variable "eks_admin_principal_arns" {
  description = "Additional IAM role/user ARNs granted cluster-admin. Required when eks_enable_bastion_host is false."
  type        = list(string)
  default     = []
}

variable "eks_enable_ecr_pull_through_cache" {
  description = "Create the ECR pull-through cache rule for public.ecr.aws."
  type        = bool
  default     = true
}

variable "eks_ecr_pull_through_cache_prefix" {
  description = "Repository prefix for cached public.ecr.aws images."
  type        = string
  default     = "ecr-public"
}

variable "eks_enable_network_observability" {
  description = "Enable EKS Container Network Observability (Network Flow Monitor agent, scope and monitor) to see pod network traffic during inference. Billed per monitored node while enabled."
  type        = bool
  default     = true
}

variable "eks_enable_model_weights_from_s3" {
  description = "Give the vLLM service account read-only access to model weights in eks_model_weights_bucket (EKS Pod Identity)."
  type        = bool
  default     = true
}

variable "eks_model_weights_bucket" {
  description = "Name of the existing S3 bucket that holds the model weights. Terraform does not create or change it. Required when eks_enable_model_weights_from_s3 is true."
  type        = string
  default     = null
}

variable "eks_model_weights_prefix" {
  description = "Key prefix under which models are stored (e.g. \"models/\"). Read access is limited to it; an empty string grants the whole bucket."
  type        = string
  default     = "models/"
}

variable "eks_model_weights_kms_key_arn" {
  description = "KMS key ARN that encrypts the model bucket (SSE-KMS). Null when the bucket uses SSE-S3."
  type        = string
  default     = null
}

variable "eks_model_weights_reader_namespace" {
  description = "Kubernetes namespace of the service account that reads the models."
  type        = string
  default     = "inference"
}

variable "eks_model_weights_reader_service_account" {
  description = "Kubernetes service account that reads the models (the vLLM Deployment's)."
  type        = string
  default     = "vllm"
}

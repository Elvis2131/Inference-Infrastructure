################################################################################
# Only what differs between accounts or deployments of dev. Fixed dev choices are set in main.tf.
################################################################################

# --- Shared ---

variable "aws_region" {
  description = "AWS region for the dev inference environment. Must match the account stack's region."
  type        = string
  default     = "us-east-1"
}

variable "state_bucket" {
  description = "S3 bucket holding the Terraform state (the same bucket as in backend.hcl); dev reads the account stack's outputs from it."
  type        = string
}

variable "state_bucket_region" {
  description = "Region of state_bucket. Null means aws_region."
  type        = string
  default     = null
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

# --- Network (module.network) ---

variable "network_allowed_availability_zone_suffixes" {
  description = "AZ name suffixes the subnets may use (pins the zone set so new AZs are never picked up implicitly). The default covers every us-east-1 zone."
  type        = list(string)
  default     = ["a", "b", "c", "d", "e", "f"]
}

variable "network_excluded_availability_zone_ids" {
  description = "Zone IDs the subnets must never use. Zone IDs are the same in every account, zone letters are not. The default excludes use1-az3, which EKS does not support in us-east-1."
  type        = list(string)
  default     = ["use1-az3"]
}

# --- EKS (module.eks) ---

variable "eks_enable_cloudwatch_logs" {
  description = "Send EKS control plane logs to CloudWatch. Off in dev to save cost; turn on temporarily when debugging."
  type        = bool
  default     = false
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
  # Dev: one Spot GPU node at most, in a single node group that spans the AZs (Spot can use any of them), and only
  # during working hours.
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
      per_az        = false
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

variable "eks_admin_principal_arns" {
  description = "IAM role or user ARNs granted cluster-admin in addition to the bastion's role."
  type        = list(string)
  default     = []
}

variable "eks_enable_network_observability" {
  description = "Enable EKS Container Network Observability (Network Flow Monitor agent and monitor) to see pod network traffic during inference. Billed per monitored node while enabled."
  type        = bool
  default     = true
}

# --- Model access (module.model_access) ---

variable "model_access_bucket" {
  description = "Name of the existing S3 bucket that holds the model weights (under models/). Terraform does not create or change it."
  type        = string
}

variable "model_access_kms_key_arn" {
  description = "KMS key ARN that encrypts the model bucket (SSE-KMS). Null when the bucket uses SSE-S3."
  type        = string
  default     = null
}

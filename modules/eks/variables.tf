variable "project" {
  description = "Project name used as the EKS cluster name and as the prefix for resource Name tags."
  type        = string
  default     = "inference"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$", var.project)) && !can(regex("--", var.project))
    error_message = "project must be 3-64 lowercase alphanumeric characters or single hyphens, starting and ending with an alphanumeric character."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes minor version for the EKS control plane and managed node groups (e.g. \"1.37\")."
  type        = string
  default     = "1.37"
  nullable    = false

  validation {
    condition     = can(regex("^1\\.[0-9]{2}$", var.kubernetes_version))
    error_message = "kubernetes_version must be a Kubernetes minor version such as \"1.37\"."
  }
}

variable "vpc_id" {
  description = "ID of the VPC hosting the cluster (e.g. module.network.vpc_id)."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^vpc-[0-9a-f]{8,17}$", var.vpc_id))
    error_message = "vpc_id must be a valid VPC ID (vpc-xxxxxxxx)."
  }
}

variable "subnet_ids" {
  description = "Private subnet IDs (at least two, in different availability zones) for the control plane ENIs, node groups and bastion host."
  type        = list(string)
  nullable    = false

  validation {
    condition = (
      length(var.subnet_ids) >= 2 &&
      length(toset(var.subnet_ids)) == length(var.subnet_ids) &&
      alltrue([for s in var.subnet_ids : can(regex("^subnet-[0-9a-f]{8,17}$", s))])
    )
    error_message = "subnet_ids must contain at least two distinct subnet IDs (subnet-xxxxxxxx); EKS requires subnets in two or more availability zones."
  }
}

variable "enable_cloudwatch_logs" {
  description = "Ship EKS control plane logs (cluster_log_types) to a KMS-encrypted CloudWatch log group. When false, control plane logging is off and no log group is created."
  type        = bool
  default     = true
  nullable    = false
}

variable "cluster_log_types" {
  description = "Control plane log types shipped to CloudWatch Logs when enable_cloudwatch_logs is true."
  type        = list(string)
  default     = ["api", "audit", "authenticator", "controllerManager", "scheduler"]
  nullable    = false

  validation {
    condition = (
      length(toset(var.cluster_log_types)) == length(var.cluster_log_types) &&
      alltrue([for t in var.cluster_log_types : contains(["api", "audit", "authenticator", "controllerManager", "scheduler"], t)])
    )
    error_message = "cluster_log_types must contain distinct values from: api, audit, authenticator, controllerManager, scheduler."
  }

  validation {
    condition     = !var.enable_cloudwatch_logs || length(var.cluster_log_types) > 0
    error_message = "cluster_log_types must contain at least one log type when enable_cloudwatch_logs is true; set enable_cloudwatch_logs = false to turn logging off."
  }
}

variable "cluster_log_retention_days" {
  description = "Retention in days for the EKS control plane CloudWatch log group (used when enable_cloudwatch_logs is true)."
  type        = number
  default     = 365
  nullable    = false

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.cluster_log_retention_days)
    error_message = "cluster_log_retention_days must be a CloudWatch Logs supported retention value (e.g. 30, 90, 365)."
  }
}

variable "kms_key_deletion_window_days" {
  description = "Waiting period in days before the cluster KMS key is deleted after destroy."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition     = floor(var.kms_key_deletion_window_days) == var.kms_key_deletion_window_days && var.kms_key_deletion_window_days >= 7 && var.kms_key_deletion_window_days <= 30
    error_message = "kms_key_deletion_window_days must be a whole number between 7 and 30."
  }
}

variable "node_groups" {
  description = <<-EOT
    Managed node groups keyed by name. Each group picks a node `type` (cpu | gpu) and a t-shirt `size`
    (small | medium | large | xlarge) that maps to an instance type; see the module README for the size table.
    SPOT groups receive every instance type listed for the size (capacity diversification); ON_DEMAND groups use
    the first. GPU groups use the AL2023 NVIDIA AMI and carry the nvidia.com/gpu=true:NoSchedule taint.
    An optional `schedule` scales the group up and down on cron expressions (e.g. office hours only).
    `per_az = true` creates one managed node group per subnet (one per availability zone), named <name>-az<n>,
    and applies min/max/desired and the schedule sizes to each of them, so every zone gets its own nodes.
  EOT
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
      timezone = string
      scale_up = object({
        cron    = string
        desired = number
      })
      scale_down = object({
        cron    = string
        desired = number
      })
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
  }
  nullable = false

  validation {
    condition     = length(var.node_groups) > 0 && alltrue([for name in keys(var.node_groups) : can(regex("^[a-z0-9][a-z0-9-]{0,30}[a-z0-9]$", name))])
    error_message = "node_groups must contain at least one group; names must be 2-32 lowercase alphanumeric characters or hyphens."
  }

  validation {
    condition = alltrue([
      for ng in values(var.node_groups) :
      contains(["cpu", "gpu"], ng.type) &&
      contains(["small", "medium", "large", "xlarge"], ng.size) &&
      contains(["ON_DEMAND", "SPOT"], ng.capacity_type)
    ])
    error_message = "Each node group needs type in [cpu, gpu], size in [small, medium, large, xlarge] and capacity_type in [ON_DEMAND, SPOT]."
  }

  validation {
    condition = alltrue([
      for ng in values(var.node_groups) :
      floor(ng.min) == ng.min && floor(ng.max) == ng.max && floor(ng.desired) == ng.desired &&
      ng.min >= 0 && ng.max >= 1 && ng.max <= 100 && ng.min <= ng.desired && ng.desired <= ng.max
    ])
    error_message = "Each node group needs whole numbers with 0 <= min <= desired <= max, 1 <= max <= 100."
  }

  validation {
    condition = alltrue([
      for ng in values(var.node_groups) :
      ng.disk_size_gb == null ? true : (floor(ng.disk_size_gb) == ng.disk_size_gb && ng.disk_size_gb >= 20 && ng.disk_size_gb <= 2048)
    ])
    error_message = "disk_size_gb must be a whole number between 20 and 2048 when set."
  }

  validation {
    condition = alltrue([
      for ng in values(var.node_groups) :
      ng.schedule == null ? true : (
        trimspace(ng.schedule.timezone) != "" &&
        length(split(" ", trimspace(ng.schedule.scale_up.cron))) == 5 &&
        length(split(" ", trimspace(ng.schedule.scale_down.cron))) == 5 &&
        ng.schedule.scale_up.desired >= ng.min && ng.schedule.scale_up.desired <= ng.max &&
        ng.schedule.scale_down.desired >= ng.min && ng.schedule.scale_down.desired <= ng.max
      )
    ])
    error_message = "schedule needs a timezone, 5-field cron expressions for scale_up/scale_down, and desired counts within the group's min..max."
  }

  validation {
    condition     = anytrue([for ng in values(var.node_groups) : ng.type == "cpu" && ng.min >= 1])
    error_message = "At least one cpu node group with min >= 1 is required so cluster add-ons (CoreDNS, EBS CSI controller) always have untainted nodes to run on."
  }
}

variable "enable_bastion_host" {
  description = "Create an SSM-only bastion host (no public IP, no inbound rules) in a private subnet with kubectl and helm installed. Its instance role is granted cluster-admin."
  type        = bool
  default     = true
  nullable    = false
}

variable "bastion_instance_size" {
  description = "T-shirt size of the bastion host: small (t4g.small) or medium (t4g.medium)."
  type        = string
  default     = "small"
  nullable    = false

  validation {
    condition     = contains(["small", "medium"], var.bastion_instance_size)
    error_message = "bastion_instance_size must be small or medium."
  }
}

variable "bastion_helm_version" {
  description = "Helm release installed on the bastion host (e.g. \"v4.3.3\")."
  type        = string
  default     = "v4.3.3"
  nullable    = false

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.bastion_helm_version))
    error_message = "bastion_helm_version must look like v4.3.3."
  }
}

variable "admin_principal_arns" {
  description = "IAM role or user ARNs granted cluster-admin through EKS access entries. Required when enable_bastion_host is false, otherwise the cluster would have no administrators."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = var.enable_bastion_host || length(var.admin_principal_arns) > 0
    error_message = "admin_principal_arns must contain at least one IAM role or user ARN when enable_bastion_host is false; otherwise the cluster has no administrators."
  }

  validation {
    condition = (
      length(toset(var.admin_principal_arns)) == length(var.admin_principal_arns) &&
      alltrue([for arn in var.admin_principal_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:(role|user)/.+$", arn))])
    )
    error_message = "admin_principal_arns must be distinct IAM role or user ARNs (arn:aws:iam::<account>:role/<name>); STS assumed-role session ARNs are not accepted."
  }
}

variable "enable_ecr_pull_through_cache" {
  description = "Create an ECR pull-through cache rule for public.ecr.aws so nodes pull public images via the private ECR registry (and its VPC endpoints)."
  type        = bool
  default     = true
  nullable    = false
}

variable "ecr_pull_through_cache_prefix" {
  description = "Repository prefix for the public.ecr.aws pull-through cache. Images are referenced as <account>.dkr.ecr.<region>.amazonaws.com/<prefix>/<namespace>/<image>:<tag>."
  type        = string
  default     = "ecr-public"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$", var.ecr_pull_through_cache_prefix))
    error_message = "ecr_pull_through_cache_prefix must be 3-30 lowercase alphanumeric characters, dots, underscores or hyphens."
  }
}

variable "enable_network_observability" {
  description = "Enable EKS Container Network Observability: installs the Network Flow Monitor agent on every node (GPU nodes included) and creates a scope and monitor, so pod-to-pod and pod-to-AWS traffic shows on the cluster's Observability > Network tab. Billed per monitored node and per metric while enabled."
  type        = bool
  default     = false
  nullable    = false
}

variable "enable_model_weights_from_s3" {
  description = "Give model_weights_reader_namespace/model_weights_reader_service_account (the vLLM pods) read-only access to model weights in the existing bucket model_weights_bucket, limited to model_weights_prefix, through EKS Pod Identity."
  type        = bool
  default     = false
  nullable    = false
}

variable "model_weights_bucket" {
  description = "Name of the existing S3 bucket that holds the model weights. Required when enable_model_weights_from_s3 is true; the module does not create or change the bucket."
  type        = string
  default     = null

  validation {
    condition     = var.enable_model_weights_from_s3 ? can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.model_weights_bucket)) : true
    error_message = "model_weights_bucket must be a valid S3 bucket name when enable_model_weights_from_s3 is true."
  }
}

variable "model_weights_prefix" {
  description = "Key prefix under which models are stored (e.g. \"models/\"). Read access is limited to this prefix; an empty string grants the whole bucket."
  type        = string
  default     = "models/"
  nullable    = false

  validation {
    condition     = var.model_weights_prefix == "" || (endswith(var.model_weights_prefix, "/") && !startswith(var.model_weights_prefix, "/") && !strcontains(var.model_weights_prefix, "*"))
    error_message = "model_weights_prefix must be empty or end with \"/\", must not start with \"/\" and must not contain \"*\"."
  }
}

variable "model_weights_kms_key_arn" {
  description = "ARN of the KMS key that encrypts the model bucket (SSE-KMS). Null when the bucket uses SSE-S3."
  type        = string
  default     = null

  validation {
    condition     = var.model_weights_kms_key_arn == null || can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-f-]+$", var.model_weights_kms_key_arn))
    error_message = "model_weights_kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>)."
  }
}

variable "model_weights_reader_namespace" {
  description = "Kubernetes namespace of the service account that reads the models."
  type        = string
  default     = "inference"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", var.model_weights_reader_namespace))
    error_message = "model_weights_reader_namespace must be a valid Kubernetes namespace name."
  }
}

variable "model_weights_reader_service_account" {
  description = "Kubernetes service account that reads the models."
  type        = string
  default     = "vllm"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$", var.model_weights_reader_service_account))
    error_message = "model_weights_reader_service_account must be a valid Kubernetes service account name."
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

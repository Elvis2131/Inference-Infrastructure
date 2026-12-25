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

variable "addon_versions" {
  description = <<-EOT
    Exact EKS add-on versions. Defaults are AWS's default versions for Kubernetes 1.37 (aws eks describe-addon-versions
    --kubernetes-version 1.37); change them together with kubernetes_version. Every add-on the module installs needs an entry.
  EOT
  type        = map(string)
  default = {
    "vpc-cni"                           = "v1.23.3-eksbuild.2"
    "kube-proxy"                        = "v1.37.0-eksbuild.45"
    "eks-pod-identity-agent"            = "v1.4.1-eksbuild.3"
    "coredns"                           = "v1.14.7-eksbuild.42"
    "aws-ebs-csi-driver"                = "v1.70.0-eksbuild.1"
    "aws-network-flow-monitoring-agent" = "v1.1.9-eksbuild.3"
  }
  nullable = false

  validation {
    condition = alltrue([
      for name in ["vpc-cni", "kube-proxy", "eks-pod-identity-agent", "coredns", "aws-ebs-csi-driver", "aws-network-flow-monitoring-agent"] :
      can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", var.addon_versions[name]))
    ])
    error_message = "addon_versions must give a version like v1.23.3-eksbuild.2 for vpc-cni, kube-proxy, eks-pod-identity-agent, coredns, aws-ebs-csi-driver and aws-network-flow-monitoring-agent."
  }

  validation {
    condition     = startswith(lookup(var.addon_versions, "kube-proxy", ""), "v${var.kubernetes_version}.")
    error_message = "addon_versions[\"kube-proxy\"] must match kubernetes_version (v<kubernetes_version>.x-eksbuild.y)."
  }
}

variable "ami_release_versions" {
  description = <<-EOT
    EKS-optimized AMI release per node type (cpu: AL2023_ARM_64_STANDARD, gpu: AL2023_x86_64_NVIDIA), so nodes only change
    when this changes. Current release: aws ssm get-parameter --name
    /aws/service/eks/optimized-ami/<kubernetes_version>/amazon-linux-2023/<arm64/standard|x86_64/nvidia>/recommended/release_version
  EOT
  type = object({
    cpu = string
    gpu = string
  })
  default = {
    cpu = "1.37.4-20261220"
    gpu = "1.37.4-20261220"
  }
  nullable = false

  validation {
    condition = alltrue([
      for v in [var.ami_release_versions.cpu, var.ami_release_versions.gpu] :
      can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+-[0-9]{8}$", v)) && startswith(v, "${var.kubernetes_version}.")
    ])
    error_message = "ami_release_versions must be AMI releases like 1.37.4-20261220 for kubernetes_version."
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

variable "admin_principal_arns" {
  description = "IAM role or user ARNs granted cluster-admin through EKS access entries. Components with their own access entry (such as modules/bastion) are not listed here. With none of either, the cluster has no administrators."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = (
      length(toset(var.admin_principal_arns)) == length(var.admin_principal_arns) &&
      alltrue([for arn in var.admin_principal_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:(role|user)/.+$", arn))])
    )
    error_message = "admin_principal_arns must be distinct IAM role or user ARNs (arn:aws:iam::<account>:role/<name>); STS assumed-role session ARNs are not accepted."
  }
}

variable "enable_ecr_pull_through_cache" {
  description = "Let nodes use the account's ECR pull-through cache for public.ecr.aws (the rule itself lives in the account stack, account/): grants the node role permission to create cache repositories under ecr_pull_through_cache_prefix and import images into them."
  type        = bool
  default     = true
  nullable    = false
}

variable "ecr_pull_through_cache_prefix" {
  description = "Repository prefix of the account's public.ecr.aws pull-through cache rule (must match account/). Images are referenced as <account>.dkr.ecr.<region>.amazonaws.com/<prefix>/<namespace>/<image>:<tag>."
  type        = string
  default     = "ecr-public"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$", var.ecr_pull_through_cache_prefix))
    error_message = "ecr_pull_through_cache_prefix must be 3-30 lowercase alphanumeric characters, dots, underscores or hyphens."
  }
}

variable "enable_network_observability" {
  description = "Enable EKS Container Network Observability: installs the Network Flow Monitor agent on every node (GPU nodes included) and creates a monitor for the cluster in the account's scope (network_flow_monitor_scope_arn), so pod-to-pod and pod-to-AWS traffic shows on the cluster's Observability > Network tab. Billed per monitored node and per metric while enabled."
  type        = bool
  default     = false
  nullable    = false
}

variable "network_flow_monitor_scope_arn" {
  description = "ARN of the account's Network Flow Monitor scope (created once per account and region in account/). Required when enable_network_observability is true."
  type        = string
  default     = null

  validation {
    condition     = !var.enable_network_observability || can(regex("^arn:aws[a-z-]*:networkflowmonitor:[a-z0-9-]+:[0-9]{12}:scope/.+$", var.network_flow_monitor_scope_arn))
    error_message = "network_flow_monitor_scope_arn must be a Network Flow Monitor scope ARN when enable_network_observability is true (see the account stack's network_flow_monitor_scope_arn output)."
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

variable "project" {
  description = "Project name, applied as the Project tag."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$", var.project)) && !can(regex("--", var.project))
    error_message = "project must be 3-64 lowercase alphanumeric characters or single hyphens, starting and ending with an alphanumeric character."
  }
}

variable "cluster_name" {
  description = "Name of the EKS cluster whose pods get access (e.g. module.eks.cluster_name)."
  type        = string
  nullable    = false
}

variable "cluster_arn" {
  description = "ARN of the EKS cluster; the role trusts EKS Pod Identity for this cluster only."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:eks:[a-z0-9-]+:[0-9]{12}:cluster/.+$", var.cluster_arn))
    error_message = "cluster_arn must be an EKS cluster ARN."
  }
}

variable "bucket" {
  description = "Name of the existing S3 bucket that holds the model weights. The module does not create or change it."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.bucket))
    error_message = "bucket must be a valid S3 bucket name."
  }
}

variable "prefix" {
  description = "Key prefix under which models are stored (e.g. \"models/\"). Read access is limited to this prefix; an empty string grants the whole bucket."
  type        = string
  default     = "models/"
  nullable    = false

  validation {
    condition     = var.prefix == "" || (endswith(var.prefix, "/") && !startswith(var.prefix, "/") && !strcontains(var.prefix, "*"))
    error_message = "prefix must be empty or end with \"/\", must not start with \"/\" and must not contain \"*\"."
  }
}

variable "kms_key_arn" {
  description = "ARN of the KMS key that encrypts the bucket (SSE-KMS). Null when the bucket uses SSE-S3."
  type        = string
  default     = null

  validation {
    condition     = var.kms_key_arn == null || can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-f-]+$", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>)."
  }
}

variable "namespace" {
  description = "Kubernetes namespace of the service account that reads the models."
  type        = string
  default     = "inference"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", var.namespace))
    error_message = "namespace must be a valid Kubernetes namespace name."
  }
}

variable "service_account" {
  description = "Kubernetes service account that reads the models."
  type        = string
  default     = "vllm"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$", var.service_account))
    error_message = "service_account must be a valid Kubernetes service account name."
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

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
  description = "Name of the EKS cluster the bastion administers (e.g. module.eks.cluster_name)."
  type        = string
  nullable    = false
}

variable "cluster_arn" {
  description = "ARN of the EKS cluster; the bastion role may call eks:DescribeCluster on it only."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:eks:[a-z0-9-]+:[0-9]{12}:cluster/.+$", var.cluster_arn))
    error_message = "cluster_arn must be an EKS cluster ARN."
  }
}

variable "cluster_security_group_id" {
  description = "The cluster security group (e.g. module.eks.cluster_security_group_id); it gets an HTTPS ingress rule from the bastion."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^sg-[0-9a-f]{8,17}$", var.cluster_security_group_id))
    error_message = "cluster_security_group_id must be a security group ID (sg-xxxxxxxx)."
  }
}

variable "kubernetes_version" {
  description = "Cluster Kubernetes minor version; the bastion installs the latest kubectl patch of it."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^1\\.[0-9]{2}$", var.kubernetes_version))
    error_message = "kubernetes_version must be a Kubernetes minor version such as \"1.37\"."
  }
}

variable "vpc_id" {
  description = "ID of the VPC hosting the cluster."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^vpc-[0-9a-f]{8,17}$", var.vpc_id))
    error_message = "vpc_id must be a valid VPC ID (vpc-xxxxxxxx)."
  }
}

variable "subnet_id" {
  description = "Private subnet for the bastion (no public IP is assigned)."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^subnet-[0-9a-f]{8,17}$", var.subnet_id))
    error_message = "subnet_id must be a valid subnet ID (subnet-xxxxxxxx)."
  }
}

variable "instance_size" {
  description = "Bastion size: small (t4g.small) or medium (t4g.medium)."
  type        = string
  default     = "small"
  nullable    = false

  validation {
    condition     = contains(["small", "medium"], var.instance_size)
    error_message = "instance_size must be small or medium."
  }
}

variable "helm_version" {
  description = "Helm release installed at boot (checksum-verified)."
  type        = string
  # renovate: datasource=github-releases depName=helm/helm
  default  = "v4.3.3"
  nullable = false

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.helm_version))
    error_message = "helm_version must look like v4.3.3."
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

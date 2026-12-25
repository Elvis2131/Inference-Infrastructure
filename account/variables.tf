variable "aws_region" {
  description = "Region of the regional account resources (ECR pull-through cache rule, Network Flow Monitor scope). Use the clusters' region."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, applied as the Project tag and used in resource names."
  type        = string
  default     = "inference"
}

variable "additional_tags" {
  description = "Tag maps appended to the default tags."
  type        = list(map(string))
  default     = []
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget for the whole account, in USD."
  type        = number

  validation {
    condition     = var.monthly_budget_usd > 0
    error_message = "monthly_budget_usd must be greater than 0."
  }
}

variable "budget_alert_emails" {
  description = "Email addresses that receive budget alerts."
  type        = list(string)

  validation {
    condition     = length(var.budget_alert_emails) > 0 && alltrue([for e in var.budget_alert_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))])
    error_message = "budget_alert_emails must contain at least one valid email address."
  }
}

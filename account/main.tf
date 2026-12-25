################################################################################
# Account stack: resources that exist once per AWS account (and region), shared by every cluster and environment.
# It has its own state; environments read its outputs (see environments/dev/main.tf).
################################################################################

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # Cache repository prefix for public.ecr.aws; clusters reference images as
  # <account>.dkr.ecr.<region>.amazonaws.com/ecr-public/<namespace>/<image>.
  ecr_pull_through_cache_prefix = "ecr-public"
}

# Pull-through cache for Amazon ECR Public. AWS fetches an upstream image on its first pull, so nodes only talk to the
# account's private registry. One rule per prefix per region: a second cluster must reuse it, not create another.
resource "aws_ecr_pull_through_cache_rule" "ecr_public" {
  ecr_repository_prefix = local.ecr_pull_through_cache_prefix
  upstream_registry_url = "public.ecr.aws"
}

# Network Flow Monitor scope: this account in this region. Each cluster's monitor (modules/eks) is created in it.
resource "aws_networkflowmonitor_scope" "this" {
  target {
    region = var.aws_region

    target_identifier {
      target_type = "ACCOUNT"

      target_id {
        account_id = local.account_id
      }
    }
  }

  tags = { Name = "${var.project}-network-flow-monitor" }
}

# Monthly cost budget for the whole account, with email alerts at 80% and 100% of actual spend, and when the month's
# forecast passes 100%.
resource "aws_budgets_budget" "monthly" {
  name         = "${var.project}-monthly"
  budget_type  = "COST"
  limit_amount = format("%.2f", var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.budget_alert_emails
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.budget_alert_emails
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.budget_alert_emails
  }

  tags = { Name = "${var.project}-monthly" }
}

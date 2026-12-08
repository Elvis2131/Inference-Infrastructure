data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

locals {
  cluster_name = var.project
  account_id   = data.aws_caller_identity.current.account_id
  partition    = data.aws_partition.current.partition
  region       = data.aws_region.current.region

  # Effective control plane log types: none when CloudWatch logging is disabled.
  cluster_log_types = var.enable_cloudwatch_logs ? var.cluster_log_types : []

  cluster_admin_policy_arn = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  default_tags = merge(
    {
      Project   = var.project
      ManagedBy = "terraform"
      Module    = "eks"
    },
    var.additional_tags...
  )
}

################################################################################
# KMS key: Kubernetes secrets envelope encryption + control plane log group
################################################################################

data "aws_iam_policy_document" "kms" {
  #checkov:skip=CKV_AWS_109:Key policies must grant the account root kms:* on "*" (the key itself) so IAM policies can delegate access; this is the AWS default key policy.
  #checkov:skip=CKV_AWS_111:Key policy resource "*" refers only to this key; see CKV_AWS_109 justification.
  #checkov:skip=CKV_AWS_356:Key policy resource "*" refers only to this key; see CKV_AWS_109 justification.
  statement {
    sid       = "EnableAccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid = "AllowCloudWatchLogsForClusterLogGroup"
    actions = [
      "kms:Encrypt*",
      "kms:Decrypt*",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*",
    ]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["logs.${local.region}.amazonaws.com"]
    }

    condition {
      test     = "ArnEquals"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:/aws/eks/${local.cluster_name}/cluster"]
    }
  }
}

resource "aws_kms_key" "this" {
  description             = "EKS ${local.cluster_name}: Kubernetes secrets encryption and control plane logs"
  enable_key_rotation     = true
  deletion_window_in_days = var.kms_key_deletion_window_days
  policy                  = data.aws_iam_policy_document.kms.json

  tags = merge(local.default_tags, { Name = "${local.cluster_name}-eks" })
}

resource "aws_kms_alias" "this" {
  name          = "alias/${local.cluster_name}-eks"
  target_key_id = aws_kms_key.this.key_id
}

resource "aws_cloudwatch_log_group" "cluster" {
  # EKS writes control plane logs to this fixed name; creating it first lets us own retention and encryption.
  # Not created when enable_cloudwatch_logs is false (e.g. dev), so there is nothing to store or pay for.
  count = var.enable_cloudwatch_logs ? 1 : 0

  name              = "/aws/eks/${local.cluster_name}/cluster"
  retention_in_days = var.cluster_log_retention_days
  kms_key_id        = aws_kms_key.this.arn

  tags = merge(local.default_tags, { Name = "${local.cluster_name}-eks-control-plane" })
}

################################################################################
# Cluster
################################################################################

resource "aws_eks_cluster" "this" {
  #checkov:skip=CKV_AWS_339:Checkov's hard-coded version list stops at 1.35; EKS standard support covers 1.35-1.37 (aws eks describe-cluster-versions). Version format is validated in var.kubernetes_version.
  name     = local.cluster_name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.cluster.arn

  enabled_cluster_log_types = local.cluster_log_types

  vpc_config {
    subnet_ids              = var.subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = false
  }

  access_config {
    authentication_mode = "API"
    # Only the bastion instance role (and any admin_principal_arns) get cluster-admin; the identity running
    # Terraform does not. Note: changing this after creation forces cluster replacement.
    bootstrap_cluster_creator_admin_permissions = false
  }

  encryption_config {
    resources = ["secrets"]
    provider {
      key_arn = aws_kms_key.this.arn
    }
  }

  tags = merge(local.default_tags, { Name = local.cluster_name })

  depends_on = [
    aws_cloudwatch_log_group.cluster,
    aws_iam_role_policy_attachment.cluster,
    aws_iam_role_policy.cluster_kms,
  ]
}

################################################################################
# Access entries (cluster-admin)
################################################################################

resource "aws_eks_access_entry" "admin" {
  for_each = toset(var.admin_principal_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  type          = "STANDARD"

  tags = local.default_tags
}

resource "aws_eks_access_policy_association" "admin" {
  for_each = toset(var.admin_principal_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.admin[each.value].principal_arn
  policy_arn    = local.cluster_admin_policy_arn

  access_scope {
    type = "cluster"
  }
}

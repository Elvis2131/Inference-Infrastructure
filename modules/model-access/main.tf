################################################################################
# Read-only access to model weights in S3 for one Kubernetes service account (EKS Pod Identity).
#
# A role limited to s3://<bucket>/<prefix>, bound to <namespace>/<service_account> (the vLLM pods) on one cluster.
# The bucket itself is never created or changed here (k8s/upload-model.sh creates and fills it).
################################################################################

data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

# The bucket must be in the cluster's region: the VPC's S3 gateway endpoint only covers its own region, so weights from
# a bucket elsewhere would stream through the NAT gateway (and pay cross-region transfer).
data "aws_s3_bucket" "this" {
  bucket = var.bucket
}

locals {
  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id
  bucket_arn = "arn:${data.aws_partition.current.partition}:s3:::${var.bucket}"

  default_tags = merge(
    {
      Project   = var.project
      ManagedBy = "terraform"
      Module    = "model-access"
    },
    var.additional_tags...
  )
}

data "aws_iam_policy_document" "assume_role" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [var.cluster_arn]
    }
  }
}

data "aws_iam_policy_document" "read" {
  statement {
    sid       = "ListModelPrefix"
    actions   = ["s3:ListBucket"]
    resources = [local.bucket_arn]

    dynamic "condition" {
      for_each = var.prefix == "" ? [] : [1]

      content {
        test     = "StringLike"
        variable = "s3:prefix"
        values   = [var.prefix, "${var.prefix}*"]
      }
    }
  }

  statement {
    sid       = "ReadModelObjects"
    actions   = ["s3:GetObject"]
    resources = ["${local.bucket_arn}/${var.prefix}*"]
  }

  dynamic "statement" {
    for_each = var.kms_key_arn == null ? [] : [var.kms_key_arn]

    content {
      sid       = "DecryptModelObjects"
      actions   = ["kms:Decrypt"]
      resources = [statement.value]

      condition {
        test     = "StringEquals"
        variable = "kms:ViaService"
        values   = ["s3.${local.region}.amazonaws.com"]
      }
    }
  }
}

resource "aws_iam_role" "this" {
  name_prefix        = "${substr(var.cluster_name, 0, 24)}-model-weights-"
  description        = "Read-only access to s3://${var.bucket}/${var.prefix} for ${var.namespace}/${var.service_account} on ${var.cluster_name} (EKS Pod Identity)"
  assume_role_policy = data.aws_iam_policy_document.assume_role.json

  tags = local.default_tags
}

resource "aws_iam_role_policy" "read" {
  name   = "read-model-weights"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.read.json
}

resource "aws_eks_pod_identity_association" "this" {
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = var.service_account
  role_arn        = aws_iam_role.this.arn

  tags = local.default_tags

  lifecycle {
    precondition {
      condition     = data.aws_s3_bucket.this.bucket_region == local.region
      error_message = "Model bucket ${var.bucket} is in ${data.aws_s3_bucket.this.bucket_region}, but the cluster is in ${local.region}. Use a bucket in ${local.region}: the S3 gateway endpoint only covers its own region, so weights would otherwise stream through the NAT gateway."
    }
  }
}

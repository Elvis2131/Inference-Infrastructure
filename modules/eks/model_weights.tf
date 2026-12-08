################################################################################
# Model weights from S3 (EKS Pod Identity)
#
# Created only when enable_model_weights_from_s3 is true: a read-only role for an existing S3 bucket, limited to
# model_weights_prefix, bound to model_weights_reader_namespace/model_weights_reader_service_account (the vLLM pods) through EKS Pod Identity.
# The bucket itself is never created or changed here.
################################################################################

locals {
  model_weights_count      = var.enable_model_weights_from_s3 ? 1 : 0
  model_weights_bucket_arn = "arn:${local.partition}:s3:::${coalesce(var.model_weights_bucket, "unset")}"
}

data "aws_iam_policy_document" "model_weights_reader_assume_role" {
  count = local.model_weights_count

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
      values   = [aws_eks_cluster.this.arn]
    }
  }
}

data "aws_iam_policy_document" "model_weights_reader" {
  count = local.model_weights_count

  statement {
    sid       = "ListModelPrefix"
    actions   = ["s3:ListBucket"]
    resources = [local.model_weights_bucket_arn]

    dynamic "condition" {
      for_each = var.model_weights_prefix == "" ? [] : [1]

      content {
        test     = "StringLike"
        variable = "s3:prefix"
        values   = [var.model_weights_prefix, "${var.model_weights_prefix}*"]
      }
    }
  }

  statement {
    sid       = "ReadModelObjects"
    actions   = ["s3:GetObject"]
    resources = ["${local.model_weights_bucket_arn}/${var.model_weights_prefix}*"]
  }

  dynamic "statement" {
    for_each = var.model_weights_kms_key_arn == null ? [] : [var.model_weights_kms_key_arn]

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

resource "aws_iam_role" "model_weights_reader" {
  count = local.model_weights_count

  name_prefix        = "${substr(local.cluster_name, 0, 24)}-model-weights-"
  description        = "Read-only access to s3://${var.model_weights_bucket}/${var.model_weights_prefix} for ${var.model_weights_reader_namespace}/${var.model_weights_reader_service_account} on ${local.cluster_name} (EKS Pod Identity)"
  assume_role_policy = data.aws_iam_policy_document.model_weights_reader_assume_role[0].json

  tags = local.default_tags
}

resource "aws_iam_role_policy" "model_weights_reader" {
  count = local.model_weights_count

  name   = "read-model-weights"
  role   = aws_iam_role.model_weights_reader[0].id
  policy = data.aws_iam_policy_document.model_weights_reader[0].json
}

resource "aws_eks_pod_identity_association" "model_weights_reader" {
  count = local.model_weights_count

  cluster_name    = aws_eks_cluster.this.name
  namespace       = var.model_weights_reader_namespace
  service_account = var.model_weights_reader_service_account
  role_arn        = aws_iam_role.model_weights_reader[0].arn

  tags = local.default_tags

  depends_on = [aws_eks_addon.before_compute]
}

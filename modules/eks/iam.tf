################################################################################
# Cluster role
################################################################################

data "aws_iam_policy_document" "cluster_assume_role" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name_prefix        = "${substr(local.cluster_name, 0, 24)}-cluster-"
  description        = "EKS control plane role for ${local.cluster_name}"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume_role.json

  tags = local.default_tags
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
}

data "aws_iam_policy_document" "cluster_kms" {
  statement {
    sid       = "UseClusterKeyForSecretsEncryption"
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:ListGrants", "kms:DescribeKey"]
    resources = [aws_kms_key.this.arn]
  }
}

resource "aws_iam_role_policy" "cluster_kms" {
  name   = "secrets-encryption-kms"
  role   = aws_iam_role.cluster.id
  policy = data.aws_iam_policy_document.cluster_kms.json
}

################################################################################
# Node role (shared by all managed node groups)
################################################################################

data "aws_iam_policy_document" "node_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name_prefix        = "${substr(local.cluster_name, 0, 24)}-node-"
  description        = "EKS managed node group role for ${local.cluster_name}"
  assume_role_policy = data.aws_iam_policy_document.node_assume_role.json

  tags = local.default_tags
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",
    "AmazonEKS_CNI_Policy",
    "AmazonEC2ContainerRegistryPullOnly",
  ])

  role       = aws_iam_role.node.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value}"
}

data "aws_iam_policy_document" "node_pull_through_cache" {
  count = var.enable_ecr_pull_through_cache ? 1 : 0

  statement {
    sid = "PullThroughCacheImport"
    # First pull of an upstream image creates the cache repository and imports the image.
    actions = ["ecr:BatchImportUpstreamImage", "ecr:CreateRepository"]
    resources = [
      "arn:${local.partition}:ecr:${local.region}:${local.account_id}:repository/${var.ecr_pull_through_cache_prefix}/*",
    ]
  }
}

resource "aws_iam_role_policy" "node_pull_through_cache" {
  count = var.enable_ecr_pull_through_cache ? 1 : 0

  name   = "ecr-pull-through-cache"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node_pull_through_cache[0].json
}

################################################################################
# EBS CSI driver role (EKS Pod Identity)
################################################################################

data "aws_iam_policy_document" "pod_identity_assume_role" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ebs_csi" {
  name_prefix        = "${substr(local.cluster_name, 0, 24)}-ebs-csi-"
  description        = "EBS CSI driver controller role for ${local.cluster_name} (EKS Pod Identity)"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume_role.json

  tags = local.default_tags
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.ebs_csi.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

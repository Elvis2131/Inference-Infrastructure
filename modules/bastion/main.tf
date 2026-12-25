################################################################################
# Bastion host for a private EKS cluster: SSM Session Manager only (no public IP, no inbound rules).
# Its instance role gets its own cluster-admin access entry, so the cluster module needs no knowledge of it.
################################################################################

data "aws_region" "current" {}

data "aws_partition" "current" {}

locals {
  region    = data.aws_region.current.region
  partition = data.aws_partition.current.partition
  name      = "${var.cluster_name}-bastion"

  instance_types = {
    small  = "t4g.small"
    medium = "t4g.medium"
  }

  default_tags = merge(
    {
      Project   = var.project
      ManagedBy = "terraform"
      Module    = "bastion"
    },
    var.additional_tags...
  )
}

data "aws_ssm_parameter" "ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

################################################################################
# IAM: SSM access plus eks:DescribeCluster (for `aws eks update-kubeconfig`)
################################################################################

data "aws_iam_policy_document" "assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name_prefix        = "${substr(var.cluster_name, 0, 24)}-bastion-"
  description        = "EKS ${var.cluster_name} bastion instance role (cluster-admin via access entry)"
  assume_role_policy = data.aws_iam_policy_document.assume_role.json

  tags = local.default_tags
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "eks" {
  statement {
    sid       = "DescribeCluster"
    actions   = ["eks:DescribeCluster"]
    resources = [var.cluster_arn]
  }
}

resource "aws_iam_role_policy" "eks" {
  name   = "eks-describe-cluster"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.eks.json
}

resource "aws_iam_instance_profile" "this" {
  name_prefix = "${substr(var.cluster_name, 0, 24)}-bastion-"
  role        = aws_iam_role.this.name

  tags = local.default_tags
}

################################################################################
# Cluster access: the bastion's own access entry (cluster-admin)
################################################################################

resource "aws_eks_access_entry" "this" {
  cluster_name  = var.cluster_name
  principal_arn = aws_iam_role.this.arn
  type          = "STANDARD"

  tags = local.default_tags
}

resource "aws_eks_access_policy_association" "admin" {
  cluster_name  = var.cluster_name
  principal_arn = aws_eks_access_entry.this.principal_arn
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}

################################################################################
# Network: no inbound; HTTPS out; Kubernetes API reachable from the bastion
################################################################################

resource "aws_security_group" "this" {
  name_prefix = "${local.name}-"
  description = "EKS bastion: no inbound; HTTPS egress for SSM, EKS API and tool downloads."
  vpc_id      = var.vpc_id

  tags = merge(local.default_tags, { Name = "${local.name}-sg" })

  lifecycle {
    create_before_destroy = true
  }
}

#trivy:ignore:AVD-AWS-0104 Bastion needs HTTPS egress through NAT to download kubectl/helm; no inbound access exists.
resource "aws_vpc_security_group_egress_rule" "https" {
  security_group_id = aws_security_group.this.id
  description       = "HTTPS egress (SSM, EKS API, package and tool downloads)"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = local.default_tags
}

resource "aws_vpc_security_group_ingress_rule" "cluster_from_bastion" {
  security_group_id            = var.cluster_security_group_id
  description                  = "Kubernetes API access from the bastion host"
  referenced_security_group_id = aws_security_group.this.id
  from_port                    = 443
  to_port                      = 443
  ip_protocol                  = "tcp"

  tags = local.default_tags
}

################################################################################
# Instance
################################################################################

resource "aws_instance" "this" {
  ami                         = data.aws_ssm_parameter.ami.value
  instance_type               = local.instance_types[var.instance_size]
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [aws_security_group.this.id]
  iam_instance_profile        = aws_iam_instance_profile.this.name
  associate_public_ip_address = false
  monitoring                  = true
  ebs_optimized               = true

  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    cluster_name       = var.cluster_name
    region             = local.region
    kubernetes_version = var.kubernetes_version
    helm_version       = var.helm_version
  })
  user_data_replace_on_change = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 20
    encrypted             = true
    delete_on_termination = true
  }

  tags        = merge(local.default_tags, { Name = local.name })
  volume_tags = merge(local.default_tags, { Name = local.name })

  lifecycle {
    # New AL2023 AMIs are published regularly; don't replace the bastion on every apply. Patch in place via dnf.
    ignore_changes = [ami]
  }

  # The boot script calls `aws eks update-kubeconfig`, which needs the access entry and API reachability first.
  depends_on = [
    aws_iam_role_policy_attachment.ssm,
    aws_iam_role_policy.eks,
    aws_eks_access_policy_association.admin,
    aws_vpc_security_group_ingress_rule.cluster_from_bastion,
  ]
}

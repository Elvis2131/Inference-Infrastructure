################################################################################
# Bastion host: SSM Session Manager only (no public IP, no inbound rules).
# Its instance role is granted cluster-admin through an EKS access entry, making it
# the default administrative entry point to the private cluster endpoint.
################################################################################

locals {
  bastion_instance_types = {
    small  = "t4g.small"
    medium = "t4g.medium"
  }
}

data "aws_ssm_parameter" "bastion_ami" {
  count = var.enable_bastion_host ? 1 : 0

  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

data "aws_iam_policy_document" "bastion_assume_role" {
  count = var.enable_bastion_host ? 1 : 0

  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "bastion" {
  count = var.enable_bastion_host ? 1 : 0

  name_prefix        = "${substr(local.cluster_name, 0, 24)}-bastion-"
  description        = "EKS ${local.cluster_name} bastion instance role (cluster-admin via access entry)"
  assume_role_policy = data.aws_iam_policy_document.bastion_assume_role[0].json

  tags = local.default_tags
}

resource "aws_iam_role_policy_attachment" "bastion_ssm" {
  count = var.enable_bastion_host ? 1 : 0

  role       = aws_iam_role.bastion[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "bastion_eks" {
  count = var.enable_bastion_host ? 1 : 0

  statement {
    sid       = "DescribeCluster"
    actions   = ["eks:DescribeCluster"]
    resources = [aws_eks_cluster.this.arn]
  }
}

resource "aws_iam_role_policy" "bastion_eks" {
  count = var.enable_bastion_host ? 1 : 0

  name   = "eks-describe-cluster"
  role   = aws_iam_role.bastion[0].id
  policy = data.aws_iam_policy_document.bastion_eks[0].json
}

resource "aws_iam_instance_profile" "bastion" {
  count = var.enable_bastion_host ? 1 : 0

  name_prefix = "${substr(local.cluster_name, 0, 24)}-bastion-"
  role        = aws_iam_role.bastion[0].name

  tags = local.default_tags
}

resource "aws_eks_access_entry" "bastion" {
  count = var.enable_bastion_host ? 1 : 0

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_iam_role.bastion[0].arn
  type          = "STANDARD"

  tags = local.default_tags
}

resource "aws_eks_access_policy_association" "bastion" {
  count = var.enable_bastion_host ? 1 : 0

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.bastion[0].principal_arn
  policy_arn    = local.cluster_admin_policy_arn

  access_scope {
    type = "cluster"
  }
}

resource "aws_security_group" "bastion" {
  count = var.enable_bastion_host ? 1 : 0

  name_prefix = "${local.cluster_name}-bastion-"
  description = "EKS bastion: no inbound; HTTPS egress for SSM, EKS API and tool downloads."
  vpc_id      = var.vpc_id

  tags = merge(local.default_tags, { Name = "${local.cluster_name}-bastion-sg" })

  lifecycle {
    create_before_destroy = true
  }
}

#trivy:ignore:AVD-AWS-0104 Bastion needs HTTPS egress through NAT to download kubectl/helm/terraform; no inbound access exists.
resource "aws_vpc_security_group_egress_rule" "bastion_https" {
  count = var.enable_bastion_host ? 1 : 0

  security_group_id = aws_security_group.bastion[0].id
  description       = "HTTPS egress (SSM, EKS API, package and tool downloads)"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = local.default_tags
}

resource "aws_vpc_security_group_ingress_rule" "cluster_from_bastion" {
  count = var.enable_bastion_host ? 1 : 0

  security_group_id            = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  description                  = "Kubernetes API access from the bastion host"
  referenced_security_group_id = aws_security_group.bastion[0].id
  from_port                    = 443
  to_port                      = 443
  ip_protocol                  = "tcp"

  tags = local.default_tags
}

resource "aws_instance" "bastion" {
  count = var.enable_bastion_host ? 1 : 0

  ami                         = data.aws_ssm_parameter.bastion_ami[0].value
  instance_type               = local.bastion_instance_types[var.bastion_instance_size]
  subnet_id                   = var.subnet_ids[0]
  vpc_security_group_ids      = [aws_security_group.bastion[0].id]
  iam_instance_profile        = aws_iam_instance_profile.bastion[0].name
  associate_public_ip_address = false
  monitoring                  = true
  ebs_optimized               = true

  user_data = templatefile("${path.module}/templates/bastion_user_data.sh.tftpl", {
    cluster_name       = aws_eks_cluster.this.name
    region             = local.region
    kubernetes_version = var.kubernetes_version
    helm_version       = var.bastion_helm_version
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

  tags        = merge(local.default_tags, { Name = "${local.cluster_name}-bastion" })
  volume_tags = merge(local.default_tags, { Name = "${local.cluster_name}-bastion" })

  lifecycle {
    # New AL2023 AMIs are published regularly; don't replace the bastion on every apply. Patch in place via dnf.
    ignore_changes = [ami]
  }

  depends_on = [
    aws_iam_role_policy_attachment.bastion_ssm,
    aws_eks_access_policy_association.bastion,
    aws_vpc_security_group_ingress_rule.cluster_from_bastion,
  ]
}

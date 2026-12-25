mock_provider "aws" {
  override_data {
    target = data.aws_region.current
    values = {
      region = "us-east-1"
    }
  }

  override_data {
    target = data.aws_partition.current
    values = {
      partition = "aws"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_ssm_parameter" {
    defaults = {
      value = "ami-0123456789abcdef0"
    }
  }
}

variables {
  project                   = "inference-test"
  cluster_name              = "inference-test"
  cluster_arn               = "arn:aws:eks:us-east-1:123456789012:cluster/inference-test"
  cluster_security_group_id = "sg-0123456789abcdef0"
  kubernetes_version        = "1.37"
  vpc_id                    = "vpc-0123456789abcdef0"
  subnet_id                 = "subnet-0123456789abcdef0"
}

run "private_ssm_only_bastion" {
  command = plan

  assert {
    condition = (
      aws_instance.this.instance_type == "t4g.small" &&
      aws_instance.this.associate_public_ip_address == false &&
      aws_instance.this.subnet_id == "subnet-0123456789abcdef0" &&
      aws_instance.this.metadata_options[0].http_tokens == "required" &&
      aws_instance.this.metadata_options[0].http_put_response_hop_limit == 1 &&
      aws_instance.this.root_block_device[0].encrypted == true
    )
    error_message = "The bastion must be a private t4g.small with IMDSv2 and an encrypted root volume."
  }

  assert {
    condition     = strcontains(aws_instance.this.user_data, "CLUSTER_NAME=\"inference-test\"") && strcontains(aws_instance.this.user_data, "REGION=\"us-east-1\"")
    error_message = "The boot script must target this cluster and region."
  }

  assert {
    condition = (
      aws_eks_access_entry.this.cluster_name == "inference-test" &&
      aws_eks_access_policy_association.admin.policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy" &&
      aws_eks_access_policy_association.admin.access_scope[0].type == "cluster"
    )
    error_message = "The bastion role must have its own cluster-scoped admin access entry."
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.cluster_from_bastion.security_group_id == "sg-0123456789abcdef0" &&
      aws_vpc_security_group_ingress_rule.cluster_from_bastion.from_port == 443 &&
      aws_vpc_security_group_ingress_rule.cluster_from_bastion.to_port == 443
    )
    error_message = "The cluster security group must allow 443 from the bastion."
  }

  assert {
    condition     = aws_vpc_security_group_egress_rule.https.from_port == 443 && aws_vpc_security_group_egress_rule.https.to_port == 443
    error_message = "The bastion may only egress HTTPS."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.ssm.policy_arn == "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
    error_message = "The bastion role must have the SSM core policy for Session Manager."
  }
}

run "medium_bastion" {
  command = plan

  variables {
    instance_size = "medium"
  }

  assert {
    condition     = aws_instance.this.instance_type == "t4g.medium"
    error_message = "instance_size = medium must map to t4g.medium."
  }
}

run "reject_unknown_size" {
  command = plan

  variables {
    instance_size = "large"
  }

  expect_failures = [var.instance_size]
}

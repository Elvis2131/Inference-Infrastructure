################################################################################
# State moves for the split of the bastion, model access, ECR cache rule and flow monitor scope out of modules/eks.
#
# Within this state, moved blocks rename addresses so existing objects are kept, not replaced.
# Across states (to account/), removed blocks drop the objects from this state without destroying them; account/ then
# imports them (see account/README.md). Check that `terraform plan` shows no destroys before applying.
# These blocks can be deleted once every deployment of this stack has applied them.
################################################################################

# --- Bastion: module.eks -> module.bastion ---

moved {
  from = module.eks.aws_iam_role.bastion[0]
  to   = module.bastion.aws_iam_role.this
}

moved {
  from = module.eks.aws_iam_role_policy_attachment.bastion_ssm[0]
  to   = module.bastion.aws_iam_role_policy_attachment.ssm
}

moved {
  from = module.eks.aws_iam_role_policy.bastion_eks[0]
  to   = module.bastion.aws_iam_role_policy.eks
}

moved {
  from = module.eks.aws_iam_instance_profile.bastion[0]
  to   = module.bastion.aws_iam_instance_profile.this
}

moved {
  from = module.eks.aws_eks_access_entry.bastion[0]
  to   = module.bastion.aws_eks_access_entry.this
}

moved {
  from = module.eks.aws_eks_access_policy_association.bastion[0]
  to   = module.bastion.aws_eks_access_policy_association.admin
}

moved {
  from = module.eks.aws_security_group.bastion[0]
  to   = module.bastion.aws_security_group.this
}

moved {
  from = module.eks.aws_vpc_security_group_egress_rule.bastion_https[0]
  to   = module.bastion.aws_vpc_security_group_egress_rule.https
}

moved {
  from = module.eks.aws_vpc_security_group_ingress_rule.cluster_from_bastion[0]
  to   = module.bastion.aws_vpc_security_group_ingress_rule.cluster_from_bastion
}

moved {
  from = module.eks.aws_instance.bastion[0]
  to   = module.bastion.aws_instance.this
}

# --- Model weights reader: module.eks -> module.model_access ---

moved {
  from = module.eks.aws_iam_role.model_weights_reader[0]
  to   = module.model_access.aws_iam_role.this
}

moved {
  from = module.eks.aws_iam_role_policy.model_weights_reader[0]
  to   = module.model_access.aws_iam_role_policy.read
}

moved {
  from = module.eks.aws_eks_pod_identity_association.model_weights_reader[0]
  to   = module.model_access.aws_eks_pod_identity_association.this
}

# --- Account-wide resources: this state -> account/ (kept in AWS, imported there) ---

removed {
  from = module.eks.aws_ecr_pull_through_cache_rule.ecr_public

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.eks.aws_networkflowmonitor_scope.this

  lifecycle {
    destroy = false
  }
}

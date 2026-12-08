output "cluster_name" {
  description = "Name of the EKS cluster."
  value       = aws_eks_cluster.this.name
}

output "cluster_arn" {
  description = "ARN of the EKS cluster."
  value       = aws_eks_cluster.this.arn
}

output "cluster_version" {
  description = "Kubernetes version of the EKS control plane."
  value       = aws_eks_cluster.this.version
}

output "cluster_endpoint" {
  description = "Private endpoint of the Kubernetes API server (reachable only from inside the VPC)."
  value       = aws_eks_cluster.this.endpoint
}

output "cluster_certificate_authority_data" {
  description = "Base64-encoded certificate authority data for the cluster."
  value       = aws_eks_cluster.this.certificate_authority[0].data
}

output "cluster_security_group_id" {
  description = "EKS-managed cluster security group attached to the control plane ENIs and managed nodes."
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "cluster_oidc_issuer_url" {
  description = "OIDC issuer URL of the cluster (for IRSA, if needed alongside Pod Identity)."
  value       = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

output "kms_key_arn" {
  description = "ARN of the KMS key encrypting Kubernetes secrets and the control plane log group."
  value       = aws_kms_key.this.arn
}

output "node_role_arn" {
  description = "IAM role ARN shared by all managed node groups."
  value       = aws_iam_role.node.arn
}

output "node_groups" {
  description = "Per node group: EKS node group name, capacity type, instance types and AMI type."
  value = {
    for name, ng in aws_eks_node_group.this : name => {
      node_group_name = ng.node_group_name
      capacity_type   = ng.capacity_type
      instance_types  = ng.instance_types
      ami_type        = ng.ami_type
    }
  }
}

output "ecr_pull_through_cache_registry" {
  description = "Registry prefix for cached public.ecr.aws images (null when the cache is disabled). Replace public.ecr.aws with this value in image references."
  value       = var.enable_ecr_pull_through_cache ? "${local.account_id}.dkr.ecr.${local.region}.amazonaws.com/${var.ecr_pull_through_cache_prefix}" : null
}

output "bastion_instance_id" {
  description = "Instance ID of the bastion host (null when disabled)."
  value       = var.enable_bastion_host ? aws_instance.bastion[0].id : null
}

output "bastion_role_arn" {
  description = "IAM role ARN of the bastion host, which holds cluster-admin (null when disabled)."
  value       = var.enable_bastion_host ? aws_iam_role.bastion[0].arn : null
}

output "bastion_ssm_command" {
  description = "Command to open a Session Manager shell on the bastion host (null when disabled)."
  value       = var.enable_bastion_host ? "aws ssm start-session --target ${aws_instance.bastion[0].id} --region ${local.region}" : null
}

output "network_flow_monitor_arn" {
  description = "ARN of the Network Flow Monitor for this cluster, or null when enable_network_observability is false."
  value       = one(aws_networkflowmonitor_monitor.this[*].monitor_arn)
}

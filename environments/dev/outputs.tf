output "vpc_id" {
  description = "ID of the provisioned VPC."
  value       = module.network.vpc_id
}

output "private_subnet_ids" {
  description = "IDs of the private subnets for EKS nodes and inference pods."
  value       = module.network.private_subnet_ids
}

output "public_subnet_ids" {
  description = "IDs of the public subnets for NAT gateways and ingress load balancers."
  value       = module.network.public_subnet_ids
}

output "interface_vpc_endpoint_ids" {
  description = "IDs of the private AWS service interface endpoints."
  value       = module.network.interface_vpc_endpoint_ids
}

output "s3_gateway_vpc_endpoint_id" {
  description = "ID of the S3 Gateway VPC endpoint."
  value       = module.network.s3_gateway_vpc_endpoint_id
}

output "eks_cluster_name" {
  description = "Name of the EKS cluster."
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "Private Kubernetes API endpoint (reachable from inside the VPC only)."
  value       = module.eks.cluster_endpoint
}

output "eks_node_groups" {
  description = "Managed node groups with their capacity type and instance types."
  value       = module.eks.node_groups
}

output "ecr_pull_through_cache_registry" {
  description = "Use this prefix instead of public.ecr.aws in image references."
  value       = module.eks.ecr_pull_through_cache_registry
}

output "bastion_ssm_command" {
  description = "Command to open a shell on the bastion host (kubectl and helm preinstalled)."
  value       = module.eks.bastion_ssm_command
}

output "model_weights_reader_role_arn" {
  description = "Read-only IAM role that vLLM uses to stream models from S3 (EKS Pod Identity)."
  value       = module.eks.model_weights_reader_role_arn
}

output "model_weights_s3_uri" {
  description = "S3 URI prefix for models; vLLM reads s3://<bucket>/<prefix><model>/."
  value       = module.eks.model_weights_s3_uri
}

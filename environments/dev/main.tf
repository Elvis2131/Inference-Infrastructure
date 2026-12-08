module "network" {
  source = "../../modules/network"

  project = var.project

  # Sizing and addressing
  estimated_resources  = var.network_estimated_resources
  vpc_cidr             = var.network_vpc_cidr
  public_subnet_count  = var.network_public_subnet_count
  private_subnet_count = var.network_private_subnet_count
  public_subnet_cidrs  = var.network_public_subnet_cidrs
  private_subnet_cidrs = var.network_private_subnet_cidrs

  # Availability zones
  availability_zones                 = var.network_availability_zones
  allowed_availability_zone_suffixes = var.network_allowed_availability_zone_suffixes

  # Internet access
  enable_nat_gateway      = var.network_enable_nat_gateway
  single_nat_gateway      = var.network_single_nat_gateway
  map_public_ip_on_launch = var.network_map_public_ip_on_launch

  # VPC endpoints
  enable_default_vpc_endpoints     = var.network_enable_default_vpc_endpoints
  vpc_endpoints                    = var.network_vpc_endpoints
  vpc_endpoint_allowed_cidr_blocks = var.network_vpc_endpoint_allowed_cidr_blocks

  additional_tags = var.additional_tags
}

# Dev turns EKS control plane logging off to avoid CloudWatch ingestion cost (see eks_enable_cloudwatch_logs).
# The ignore is scoped to this module call, so other environments are still required to enable logging.
#trivy:ignore:AVD-AWS-0038 Dev cluster: control plane logging intentionally disabled to avoid CloudWatch cost.
module "eks" {
  source = "../../modules/eks"

  # Cluster
  project            = var.project
  kubernetes_version = var.eks_kubernetes_version
  vpc_id             = module.network.vpc_id
  subnet_ids         = module.network.private_subnet_ids

  # Control plane logging and encryption
  enable_cloudwatch_logs       = var.eks_enable_cloudwatch_logs
  cluster_log_types            = var.eks_cluster_log_types
  cluster_log_retention_days   = var.eks_cluster_log_retention_days
  kms_key_deletion_window_days = var.eks_kms_key_deletion_window_days

  # Worker nodes
  node_groups = var.eks_node_groups

  # Administrative access
  enable_bastion_host   = var.eks_enable_bastion_host
  bastion_instance_size = var.eks_bastion_instance_size
  bastion_helm_version  = var.eks_bastion_helm_version
  admin_principal_arns  = var.eks_admin_principal_arns

  # Container images
  enable_ecr_pull_through_cache = var.eks_enable_ecr_pull_through_cache
  ecr_pull_through_cache_prefix = var.eks_ecr_pull_through_cache_prefix

  # Observability
  enable_network_observability = var.eks_enable_network_observability

  # Model weights from S3
  enable_model_weights_from_s3         = var.eks_enable_model_weights_from_s3
  model_weights_bucket                 = var.eks_model_weights_bucket
  model_weights_prefix                 = var.eks_model_weights_prefix
  model_weights_kms_key_arn            = var.eks_model_weights_kms_key_arn
  model_weights_reader_namespace       = var.eks_model_weights_reader_namespace
  model_weights_reader_service_account = var.eks_model_weights_reader_service_account

  additional_tags = var.additional_tags
}

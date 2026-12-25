################################################################################
# Dev environment. Choices that are fixed for dev are written here; variables.tf holds only what differs between
# accounts or deployments (region, state bucket, naming, AZs, node groups, cost toggles, admins and the model bucket).
################################################################################

# Account-wide resources (ECR pull-through cache rule, Network Flow Monitor scope, budget) live in account/, with their
# own state in the shared S3 state bucket. Apply account/ first; this stack reads its outputs.
data "terraform_remote_state" "account" {
  backend = "s3"

  config = {
    bucket = var.state_bucket
    key    = "account/terraform.tfstate"
    region = coalesce(var.state_bucket_region, var.aws_region)
  }
}

locals {
  account = data.terraform_remote_state.account.outputs
}

module "network" {
  source = "../../modules/network"

  project = var.project

  # Sizing: the VPC CIDR is derived from the expected resource count; two public and two private subnets.
  estimated_resources  = 100
  public_subnet_count  = 2
  private_subnet_count = 2

  # Availability zones are auto-selected from the allowed suffixes, minus the excluded zone IDs (both depend on the
  # region). Exclusions use zone IDs because zone letters map to different physical zones in each account.
  allowed_availability_zone_suffixes = var.network_allowed_availability_zone_suffixes
  excluded_availability_zone_ids     = var.network_excluded_availability_zone_ids

  # One NAT gateway: nodes need it for nvcr.io and the bastion's downloads, and through it they reach every AWS API.
  enable_nat_gateway      = true
  single_nat_gateway      = true
  map_public_ip_on_launch = false

  # With NAT in place, interface endpoints only add cost in dev. The S3 gateway endpoint is free and keeps model
  # weights and ECR image layers off the NAT gateway's data charges.
  enable_default_vpc_endpoints = false
  vpc_endpoints                = ["s3"]

  additional_tags = var.additional_tags
}

# Dev turns EKS control plane logging off by default to avoid CloudWatch ingestion cost (see eks_enable_cloudwatch_logs).
# The ignore is scoped to this module call, so other environments are still required to enable logging.
#trivy:ignore:AVD-AWS-0038 Dev cluster: control plane logging intentionally disabled to avoid CloudWatch cost.
module "eks" {
  source = "../../modules/eks"

  # Cluster
  project            = var.project
  kubernetes_version = "1.37"
  vpc_id             = module.network.vpc_id
  subnet_ids         = module.network.private_subnet_ids

  # Control plane logging and encryption
  enable_cloudwatch_logs       = var.eks_enable_cloudwatch_logs
  cluster_log_retention_days   = 365
  kms_key_deletion_window_days = 7

  # Worker nodes
  node_groups = var.eks_node_groups

  # Administrative access: the bastion (module.bastion) has its own access entry; these are additional admins.
  admin_principal_arns = var.eks_admin_principal_arns

  # Container images through the account's pull-through cache (account/).
  enable_ecr_pull_through_cache = true
  ecr_pull_through_cache_prefix = local.account.ecr_pull_through_cache_prefix

  # Pod network traffic, monitored in the account's Network Flow Monitor scope (account/).
  enable_network_observability   = var.eks_enable_network_observability
  network_flow_monitor_scope_arn = local.account.network_flow_monitor_scope_arn

  additional_tags = var.additional_tags
}

# SSM-only bastion with kubectl and helm; its instance role is a cluster administrator.
module "bastion" {
  source = "../../modules/bastion"

  project                   = var.project
  cluster_name              = module.eks.cluster_name
  cluster_arn               = module.eks.cluster_arn
  cluster_security_group_id = module.eks.cluster_security_group_id
  kubernetes_version        = module.eks.cluster_version
  vpc_id                    = module.network.vpc_id
  subnet_id                 = module.network.private_subnet_ids[0]
  instance_size             = "small"

  additional_tags = var.additional_tags
}

# Read-only access to the model bucket for the vLLM pods (inference/vllm), through EKS Pod Identity.
module "model_access" {
  source = "../../modules/model-access"

  project      = var.project
  cluster_name = module.eks.cluster_name
  cluster_arn  = module.eks.cluster_arn
  bucket       = var.model_access_bucket
  prefix       = "models/"
  kms_key_arn  = var.model_access_kms_key_arn

  additional_tags = var.additional_tags
}

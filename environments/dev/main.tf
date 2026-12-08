module "network" {
  source = "../../modules/network"

  project                      = var.project
  estimated_resources          = var.estimated_resources
  public_subnet_count          = var.public_subnet_count
  private_subnet_count         = var.private_subnet_count
  enable_default_vpc_endpoints = var.enable_default_vpc_endpoints
  vpc_endpoints                = var.vpc_endpoints
  single_nat_gateway           = var.single_nat_gateway
  additional_tags              = var.additional_tags
}

module "eks" {
  source = "../../modules/eks"

  project              = var.project
  kubernetes_version   = var.kubernetes_version
  vpc_id               = module.network.vpc_id
  subnet_ids           = module.network.private_subnet_ids
  node_groups          = var.eks_node_groups
  enable_bastion_host  = var.enable_bastion_host
  admin_principal_arns = var.eks_admin_principal_arns
  additional_tags      = var.additional_tags
}

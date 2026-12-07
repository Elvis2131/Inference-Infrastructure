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

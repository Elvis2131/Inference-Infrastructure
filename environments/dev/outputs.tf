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

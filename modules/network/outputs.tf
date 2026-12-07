output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "IPv4 CIDR block of the VPC."
  value       = aws_vpc.this.cidr_block
}

output "availability_zones" {
  description = "Availability zones used by the public and private subnets."
  value       = local.availability_zones
}

output "public_subnet_ids" {
  description = "IDs of the public subnets."
  value       = aws_subnet.public[*].id
}

output "public_subnet_cidrs" {
  description = "IPv4 CIDR blocks of the public subnets."
  value       = aws_subnet.public[*].cidr_block
}

output "private_subnet_ids" {
  description = "IDs of the private subnets."
  value       = aws_subnet.private[*].id
}

output "private_subnet_cidrs" {
  description = "IPv4 CIDR blocks of the private subnets."
  value       = aws_subnet.private[*].cidr_block
}

output "internet_gateway_id" {
  description = "ID of the internet gateway."
  value       = aws_internet_gateway.this.id
}

output "nat_gateway_ids" {
  description = "IDs of the provisioned NAT gateways."
  value       = aws_nat_gateway.this[*].id
}

output "public_route_table_id" {
  description = "ID of the public route table."
  value       = aws_route_table.public.id
}

output "private_route_table_ids" {
  description = "IDs of the private route tables."
  value       = aws_route_table.private[*].id
}

output "vpc_endpoint_security_group_id" {
  description = "ID of the security group attached to interface VPC endpoints."
  value       = try(aws_security_group.vpc_endpoints[0].id, null)
}

output "s3_gateway_vpc_endpoint_id" {
  description = "ID of the S3 Gateway VPC endpoint."
  value       = try(aws_vpc_endpoint.s3_gateway[0].id, null)
}

output "interface_vpc_endpoint_ids" {
  description = "Map of service short names to interface VPC endpoint IDs."
  value       = { for k, v in aws_vpc_endpoint.interface : k => v.id }
}

output "interface_vpc_endpoint_service_names" {
  description = "Map of service short names to full AWS VPC endpoint service names."
  value       = { for k, v in aws_vpc_endpoint.interface : k => v.service_name }
}

output "default_tags" {
  description = "Resolved default tags applied to module resources."
  value       = local.default_tags
}

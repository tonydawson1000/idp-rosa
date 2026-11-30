output "vpc_id" {
  description = "VPC id."
  value       = module.vpc.vpc_id
}

output "vpc_cidr" {
  description = "VPC CIDR (used as the cluster machine CIDR)."
  value       = module.vpc.vpc_cidr_block
}

output "availability_zones" {
  description = "AZs the subnets are in."
  value       = module.vpc.azs
}

output "private_subnet_ids" {
  description = "Private subnet ids (worker nodes)."
  value       = module.vpc.private_subnets
}

output "public_subnet_ids" {
  description = "Public subnet ids (public load balancers)."
  value       = module.vpc.public_subnets
}

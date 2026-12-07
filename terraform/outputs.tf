output "vpc_id" {
  description = "ID of the VPC."
  value       = module.vpc.vpc_id
}

output "availability_zones" {
  description = "The two AZs the subnets are spread across."
  value       = local.azs
}

output "management_subnet_ids" {
  description = "Public management-tier subnet IDs (bastion, ALB, NAT gateway)."
  value       = module.vpc.public_subnets
}

output "application_subnet_ids" {
  description = "Private application-tier subnet IDs (web server ASG)."
  value       = module.vpc.private_subnets
}

output "backend_subnet_ids" {
  description = "Isolated backend-tier subnet IDs."
  value       = module.vpc.intra_subnets
}

output "nat_gateway_public_ip" {
  description = "Public IP the application tier uses for outbound traffic."
  value       = one(module.vpc.nat_public_ips)
}

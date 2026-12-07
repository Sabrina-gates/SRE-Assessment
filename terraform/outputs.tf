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

output "web_url" {
  description = "URL of the web site behind the ALB."
  value       = "http://${module.alb.dns_name}"
}

output "bastion_public_ip" {
  description = "Public IP of the management host."
  value       = module.bastion.public_ip
}

output "ssh_to_bastion" {
  description = "SSH to the management host with agent forwarding, so it can SSH on to the web servers."
  value       = "ssh -A ec2-user@${module.bastion.public_ip}"
}

output "web_asg_name" {
  description = "Name of the web server Auto Scaling group."
  value       = module.web_asg.autoscaling_group_name
}

output "alerts_topic_arn" {
  description = "SNS topic that receives CloudWatch alarm notifications."
  value       = aws_sns_topic.alerts.arn
}

output "alb_logs_bucket" {
  description = "S3 bucket holding the ALB access logs."
  value       = module.alb_logs_bucket.s3_bucket_id
}

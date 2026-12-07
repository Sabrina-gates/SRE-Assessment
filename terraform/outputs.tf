output "web_url" {
  description = "URL of the web site behind the ALB."
  value       = "http://${module.alb.dns_name}"
}

output "bastion_public_ip" {
  description = "Public IP of the management host."
  value       = module.bastion.public_ip
}

output "web_asg_name" {
  description = "Name of the web server Auto Scaling group."
  value       = module.web_asg.autoscaling_group_name
}

output "alb_logs_bucket" {
  description = "S3 bucket holding the ALB access logs."
  value       = module.alb_logs_bucket.s3_bucket_id
}

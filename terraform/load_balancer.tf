module "alb" {
  source  = "terraform-aws-modules/alb/aws"
  version = "10.5.1"

  name               = "${local.name}-alb"
  load_balancer_type = "application"
  internal           = false

  # The management tier is the only public tier, so the internet-facing ALB lives
  # there. Its security group only allows HTTP in and HTTP out to the web servers.
  vpc_id                = module.vpc.vpc_id
  subnets               = module.vpc.public_subnets
  create_security_group = false
  security_groups       = [module.alb_sg.id]

  # Off so the PoC can be torn down with terraform destroy. Turn on for anything long-lived.
  enable_deletion_protection = false

  access_logs = {
    bucket = module.alb_logs_bucket.s3_bucket_id
    prefix = "alb"
  }

  listeners = {
    http = {
      port     = 80
      protocol = "HTTP"
      forward = {
        target_group_key = "web"
      }
    }
  }

  target_groups = {
    web = {
      name        = "${local.name}-web"
      protocol    = "HTTP"
      port        = 80
      target_type = "instance"

      # The ASG registers and deregisters its own instances.
      create_attachment = false

      health_check = {
        path    = "/"
        matcher = "200"
      }
    }
  }

  # AWS checks the bucket policy when access logging is switched on, so the policy
  # must exist first.
  depends_on = [module.alb_logs_bucket]
}

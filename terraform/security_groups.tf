# All firewall rules live in this file so they can be reviewed in one place.
# Rules reference other security groups rather than IP ranges wherever possible,
# so they keep working as instances are replaced by the ASG.

module "alb_sg" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "6.0.0"

  name            = "${local.name}-alb"
  use_name_prefix = false
  description     = "Internet-facing ALB: HTTP in from anywhere, HTTP out to the web servers only"
  vpc_id          = module.vpc.vpc_id

  ingress_rules = {
    http_from_internet = {
      description = "HTTP from the internet"
      from_port   = 80
      to_port     = 80
      cidr_ipv4   = "0.0.0.0/0"
    }
  }

  egress_rules = {
    http_to_web = {
      description                  = "HTTP to the web servers"
      from_port                    = 80
      to_port                      = 80
      referenced_security_group_id = module.web_sg.id
    }
  }
}

module "bastion_sg" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "6.0.0"

  name            = "${local.name}-bastion"
  use_name_prefix = false
  description     = "Management host: SSH in from the admin range only"
  vpc_id          = module.vpc.vpc_id

  ingress_rules = {
    ssh_from_admin = {
      description = "SSH from the admin IP or range"
      from_port   = 22
      to_port     = 22
      cidr_ipv4   = var.admin_cidr
    }
  }

  # Only SSH on to the web servers, plus HTTPS for OS updates.
  egress_rules = {
    ssh_to_web = {
      description                  = "SSH to the web servers"
      from_port                    = 22
      to_port                      = 22
      referenced_security_group_id = module.web_sg.id
    }
    https_out = {
      description = "HTTPS out for package updates"
      from_port   = 443
      to_port     = 443
      cidr_ipv4   = "0.0.0.0/0"
    }
  }
}

module "web_sg" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "6.0.0"

  name            = "${local.name}-web"
  use_name_prefix = false
  description     = "Web servers: HTTP from the ALB and SSH from the management host only"
  vpc_id          = module.vpc.vpc_id

  ingress_rules = {
    http_from_alb = {
      description                  = "HTTP from the ALB"
      from_port                    = 80
      to_port                      = 80
      referenced_security_group_id = module.alb_sg.id
    }
    ssh_from_bastion = {
      description                  = "SSH from the management host"
      from_port                    = 22
      to_port                      = 22
      referenced_security_group_id = module.bastion_sg.id
    }
  }

  # Only HTTPS out (through the NAT gateway) for the Apache install and updates.
  # Replies to the ALB and the bastion don't need rules: security groups are stateful.
  egress_rules = {
    https_out = {
      description = "HTTPS out for package installs and updates"
      from_port   = 443
      to_port     = 443
      cidr_ipv4   = "0.0.0.0/0"
    }
  }
}

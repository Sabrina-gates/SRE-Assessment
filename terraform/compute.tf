# Latest Amazon Linux 2023 AMI from the public parameter AWS maintains, so no AMI ID
# is hardcoded. x86_64 matches the t2.micro the challenge requires.
data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  ami_id = data.aws_ssm_parameter.al2023_ami.insecure_value
}

# One key pair for the management host and the web servers (see the README for
# the trade-off). Only the public key is passed in, so no private key ends up in state.
resource "aws_key_pair" "admin" {
  key_name   = "${local.name}-admin"
  public_key = var.ssh_public_key
}

################################################################################
# Management host (bastion)
################################################################################

module "bastion" {
  source  = "terraform-aws-modules/ec2-instance/aws"
  version = "6.4.1"

  name          = "${local.name}-bastion"
  ami           = local.ami_id
  instance_type = local.instance_type
  key_name      = aws_key_pair.admin.key_name

  subnet_id                   = module.vpc.public_subnets[0]
  vpc_security_group_ids      = [module.bastion_sg.id]
  create_security_group       = false
  associate_public_ip_address = true

  # Don't replace the bastion just because AWS publishes a newer AMI.
  ignore_ami_changes = true
}

################################################################################
# Web servers (Auto Scaling group)
################################################################################

module "web_asg" {
  source  = "terraform-aws-modules/autoscaling/aws"
  version = "9.3.2"

  name            = "${local.name}-web"
  use_name_prefix = false
  instance_name   = "${local.name}-web"

  min_size            = local.web_min_size
  max_size            = local.web_max_size
  desired_capacity    = local.web_min_size
  vpc_zone_identifier = module.vpc.private_subnets

  traffic_source_attachments = {
    web = {
      traffic_source_identifier = module.alb.target_groups["web"].arn
      traffic_source_type       = "elbv2"
    }
  }

  # Launch template
  launch_template_name            = "${local.name}-web"
  launch_template_use_name_prefix = false
  launch_template_description     = "Amazon Linux 2023 web server running Apache"
  update_default_version          = true

  image_id        = local.ami_id
  instance_type   = local.instance_type
  key_name        = aws_key_pair.admin.key_name
  security_groups = [module.web_sg.id]
  user_data       = base64encode(templatefile("${path.module}/templates/web_user_data.sh.tftpl", { name = local.name }))

  # Wait for the whole VPC, including the NAT gateway route, so the first instances
  # can reach the package repositories when user data runs.
  depends_on = [module.vpc]
}

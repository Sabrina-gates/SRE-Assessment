locals {
  name = "${var.project_name}-${var.environment}"

  # Fixed by the challenge requirements, so they are constants rather than variables.
  vpc_cidr      = "10.1.0.0/16"
  instance_type = "t2.micro"
  web_min_size  = 2
  web_max_size  = 6

  # The first two zones (alphabetically) that can launch the instance type.
  azs = slice(sort(data.aws_ec2_instance_type_offerings.selected.locations), 0, 2)

  # One /24 per tier in each AZ. The gaps between tiers (0-1, 10-11, 20-21) leave room
  # to add a third AZ to any tier without renumbering.
  subnet_cidrs = {
    management  = [for i in range(2) : cidrsubnet(local.vpc_cidr, 8, i)]      # 10.1.0.0/24, 10.1.1.0/24
    application = [for i in range(2) : cidrsubnet(local.vpc_cidr, 8, 10 + i)] # 10.1.10.0/24, 10.1.11.0/24
    backend     = [for i in range(2) : cidrsubnet(local.vpc_cidr, 8, 20 + i)] # 10.1.20.0/24, 10.1.21.0/24
  }
}

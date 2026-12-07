data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

# t2 is an older family and is not offered in every AZ. Picking zones from this list
# means the ASG can't be spread into a zone where it can't launch instances.
data "aws_ec2_instance_type_offerings" "selected" {
  location_type = "availability-zone"

  filter {
    name   = "instance-type"
    values = [var.instance_type]
  }

  filter {
    name   = "location"
    values = data.aws_availability_zones.available.names
  }

  lifecycle {
    postcondition {
      condition     = length(self.locations) >= 2
      error_message = "Fewer than two availability zones in ${var.aws_region} offer ${var.instance_type}; choose another region or instance type."
    }
  }
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.9.0"

  name = local.name
  cidr = var.vpc_cidr
  azs  = local.azs

  # Management tier: the only subnets with a route to the internet gateway.
  # Holds the bastion, the internet-facing ALB and the NAT gateway.
  public_subnets      = local.subnet_cidrs.management
  public_subnet_names = [for az in local.azs : "${local.name}-management-${az}"]
  public_subnet_tags  = { Tier = "management" }

  # Application tier: private. Outbound only, through the NAT gateway (package installs).
  private_subnets      = local.subnet_cidrs.application
  private_subnet_names = [for az in local.azs : "${local.name}-application-${az}"]
  private_subnet_tags  = { Tier = "application" }

  # Backend tier: isolated. Its route table has only the local VPC route.
  intra_subnets      = local.subnet_cidrs.backend
  intra_subnet_names = [for az in local.azs : "${local.name}-backend-${az}"]
  intra_subnet_tags  = { Tier = "backend" }

  # One NAT gateway instead of one per AZ: cheaper for a PoC, but app-tier egress
  # depends on a single AZ. Listed as an availability gap in the README.
  enable_nat_gateway = true
  single_nat_gateway = true

  enable_dns_hostnames = true
  enable_dns_support   = true
}

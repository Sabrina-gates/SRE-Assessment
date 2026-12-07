# Plan-only checks of the challenge requirements against a mocked AWS provider,
# so they run without an AWS account: terraform test

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  override_data {
    target = data.aws_availability_zones.available
    values = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }

  override_data {
    target = data.aws_ec2_instance_type_offerings.selected
    values = { locations = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }

  override_data {
    target = data.aws_ssm_parameter.al2023_ami
    values = { insecure_value = "ami-0123456789abcdef0" }
  }

  override_data {
    target = data.aws_caller_identity.current
    values = { account_id = "123456789012" }
  }

  override_data {
    target = data.aws_region.current
    values = { region = "us-east-1" }
  }

  override_data {
    target = data.aws_partition.current
    values = { partition = "aws" }
  }
}

variables {
  admin_cidr     = "203.0.113.10/32"
  ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly test@example.com"
}

run "network" {
  command = plan

  assert {
    condition     = module.vpc.vpc_cidr_block == "10.1.0.0/16"
    error_message = "The VPC must be 10.1.0.0/16."
  }

  assert {
    condition     = length(module.vpc.azs) == 2 && length(distinct(module.vpc.azs)) == 2
    error_message = "Subnets must be spread across exactly two availability zones."
  }

  assert {
    condition     = module.vpc.public_subnets_cidr_blocks == tolist(["10.1.0.0/24", "10.1.1.0/24"])
    error_message = "Management subnets must be one /24 per AZ."
  }

  assert {
    condition     = module.vpc.private_subnets_cidr_blocks == tolist(["10.1.10.0/24", "10.1.11.0/24"])
    error_message = "Application subnets must be one /24 per AZ."
  }

  assert {
    condition     = module.vpc.intra_subnets_cidr_blocks == tolist(["10.1.20.0/24", "10.1.21.0/24"])
    error_message = "Backend subnets must be one /24 per AZ."
  }
}

run "compute" {
  command = plan

  assert {
    condition     = module.web_asg.autoscaling_group_min_size == 2 && module.web_asg.autoscaling_group_max_size == 6
    error_message = "The web ASG must have a minimum of 2 and a maximum of 6 hosts."
  }

  assert {
    condition     = local.instance_type == "t2.micro"
    error_message = "The bastion and the web servers must be t2.micro."
  }
}

run "ssh_from_anywhere_is_rejected" {
  command = plan

  variables {
    admin_cidr = "0.0.0.0/0"
  }

  expect_failures = [var.admin_cidr]
}

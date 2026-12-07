variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"

  validation {
    condition     = can(regex("^[a-z]{2}(-gov)?-[a-z]+-[0-9]$", var.aws_region))
    error_message = "aws_region must be a region code such as us-east-1."
  }
}

variable "project_name" {
  description = "Short project name, used as the prefix for resource names and as a tag."
  type        = string
  default     = "sre-challenge"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,15}$", var.project_name))
    error_message = "project_name must be 2-16 characters: lowercase letters, digits and hyphens, starting with a letter. The limit keeps ALB and target group names under AWS's 32-character cap."
  }
}

variable "environment" {
  description = "Environment name, used in resource names and as a tag."
  type        = string
  default     = "poc"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,7}$", var.environment))
    error_message = "environment must be 2-8 lowercase letters or digits, starting with a letter."
  }
}

variable "admin_cidr" {
  description = "The single IP (/32) or network range allowed to SSH to the management host."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && !endswith(var.admin_cidr, "/0")
    error_message = "admin_cidr must be a valid IPv4 CIDR such as 203.0.113.10/32, and must not open SSH to the whole internet."
  }
}

variable "ssh_public_key" {
  description = "SSH public key installed on the management host and the web servers. Only the public half ever reaches AWS or Terraform state."
  type        = string

  validation {
    condition     = can(regex("^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) ", var.ssh_public_key))
    error_message = "ssh_public_key must be an OpenSSH public key line, e.g. the contents of ~/.ssh/id_ed25519.pub."
  }
}

variable "alarm_email" {
  description = "Email address for CloudWatch alarm notifications. Leave empty to skip the email subscription; the alarms still fire and show in the console."
  type        = string
  default     = ""

  validation {
    condition     = var.alarm_email == "" || can(regex("^[^@[:space:]]+@[^@[:space:]]+\\.[^@[:space:]]+$", var.alarm_email))
    error_message = "alarm_email must be a valid email address or empty."
  }
}

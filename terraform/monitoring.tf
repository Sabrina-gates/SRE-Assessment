data "aws_region" "current" {}

data "aws_partition" "current" {}

################################################################################
# Notifications
################################################################################

# Left unencrypted on purpose: CloudWatch can't publish to a topic encrypted with the
# AWS-managed SNS key, and a customer-managed KMS key is out of scope for this PoC.
resource "aws_sns_topic" "alerts" {
  name = "${local.name}-alerts"
}

# AWS emails a confirmation link; alerts only arrive once it has been accepted.
resource "aws_sns_topic_subscription" "alerts_email" {
  count = var.alarm_email == "" ? 0 : 1

  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

locals {
  alert_actions = [aws_sns_topic.alerts.arn]

  web_target_group_dimensions = {
    LoadBalancer = module.alb.arn_suffix
    TargetGroup  = module.alb.target_groups["web"].arn_suffix
  }
}

################################################################################
# Web tier
################################################################################

resource "aws_cloudwatch_metric_alarm" "web_no_healthy_hosts" {
  alarm_name        = "${local.name}-web-no-healthy-hosts"
  alarm_description = "No web server is passing the ALB health check, so the site is down."

  namespace   = "AWS/ApplicationELB"
  metric_name = "HealthyHostCount"
  dimensions  = local.web_target_group_dimensions
  statistic   = "Minimum"
  period      = 60

  comparison_operator = "LessThanThreshold"
  threshold           = 1
  evaluation_periods  = 2
  treat_missing_data  = "breaching"

  alarm_actions = local.alert_actions
  ok_actions    = local.alert_actions
}

resource "aws_cloudwatch_metric_alarm" "web_unhealthy_hosts" {
  alarm_name        = "${local.name}-web-unhealthy-hosts"
  alarm_description = "At least one web server has been failing the ALB health check for 3 minutes. The ALB has stopped sending it traffic; check Apache on that instance."

  namespace   = "AWS/ApplicationELB"
  metric_name = "UnHealthyHostCount"
  dimensions  = local.web_target_group_dimensions
  statistic   = "Maximum"
  period      = 60

  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  evaluation_periods  = 3
  treat_missing_data  = "notBreaching"

  alarm_actions = local.alert_actions
  ok_actions    = local.alert_actions
}

################################################################################
# Management host
################################################################################

# A failed system status check means a problem with the AWS host underneath the
# instance. The recover action moves the instance to healthy hardware, keeping its
# ID, private IP and EBS volume.
resource "aws_cloudwatch_metric_alarm" "bastion_system_check" {
  alarm_name        = "${local.name}-bastion-system-check"
  alarm_description = "The bastion failed its EC2 system status check. CloudWatch is recovering it onto new hardware."

  namespace   = "AWS/EC2"
  metric_name = "StatusCheckFailed_System"
  dimensions = {
    InstanceId = module.bastion.id
  }
  statistic = "Maximum"
  period    = 60

  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  evaluation_periods  = 2

  alarm_actions = concat(
    ["arn:${data.aws_partition.current.partition}:automate:${data.aws_region.current.region}:ec2:recover"],
    local.alert_actions,
  )
  ok_actions = local.alert_actions
}

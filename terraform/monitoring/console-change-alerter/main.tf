# Purpose: notify a team by email when someone changes scaling or capacity
# settings through the AWS console, so the change can be written back to
# Terraform instead of being forgotten and reverted by a later apply.
#
# Inputs: name_prefix, alert_emails, optionally watched_event_sources,
# watched_event_names and tags. The AWS provider must be configured by the
# caller. The rule is regional: instantiate the module once per region that
# holds production resources.
#
# Usage: module "console_change_alerter" { source = "./console-change-alerter" ... }

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

variable "name_prefix" {
  description = "Prefix for the EventBridge rule and SNS topic names."
  type        = string
}

variable "alert_emails" {
  description = "Email addresses that receive console change alerts. Each address must confirm the SNS subscription."
  type        = list(string)

  validation {
    condition     = length(var.alert_emails) > 0
    error_message = "alert_emails must contain at least one address."
  }
}

variable "watched_event_sources" {
  description = "CloudTrail event sources whose console write calls raise an alert."
  type        = list(string)
  default = [
    "autoscaling.amazonaws.com",
    "application-autoscaling.amazonaws.com",
    "ecs.amazonaws.com",
    "eks.amazonaws.com",
    "rds.amazonaws.com",
    "ec2.amazonaws.com",
  ]
}

variable "watched_event_names" {
  description = "CloudTrail API call names that count as a capacity or sizing change."
  type        = list(string)
  default = [
    "SetDesiredCapacity",
    "UpdateAutoScalingGroup",
    "RegisterScalableTarget",
    "UpdateService",
    "UpdateNodegroupConfig",
    "ModifyDBInstance",
    "ModifyDBCluster",
    "ModifyInstanceAttribute",
    "ModifyVolume",
  ]
}

variable "tags" {
  description = "Tags applied to the resources created by this module."
  type        = map(string)
  default     = {}
}

resource "aws_sns_topic" "console_changes" {
  name = "${var.name_prefix}-console-changes"
  tags = var.tags
}

resource "aws_sns_topic_subscription" "email" {
  for_each = toset(var.alert_emails)

  topic_arn = aws_sns_topic.console_changes.arn
  protocol  = "email"
  endpoint  = each.value
}

# Management events reach the default event bus without a CloudTrail trail.
# sessionCredentialFromConsole separates console sessions from CI and
# automation, which must keep applying changes without raising alerts.
resource "aws_cloudwatch_event_rule" "console_changes" {
  name        = "${var.name_prefix}-console-changes"
  description = "Capacity or sizing changes made from the AWS console"
  tags        = var.tags

  event_pattern = jsonencode({
    "detail-type" = ["AWS API Call via CloudTrail"]
    detail = {
      sessionCredentialFromConsole = ["true"]
      readOnly                     = [false]
      eventSource                  = var.watched_event_sources
      eventName                    = var.watched_event_names
    }
  })
}

resource "aws_cloudwatch_event_target" "notify" {
  rule      = aws_cloudwatch_event_rule.console_changes.name
  target_id = "sns"
  arn       = aws_sns_topic.console_changes.arn

  input_transformer {
    input_paths = {
      user   = "$.detail.userIdentity.arn"
      action = "$.detail.eventName"
      source = "$.detail.eventSource"
      region = "$.detail.awsRegion"
      time   = "$.detail.eventTime"
    }
    input_template = "\"Console change <action> on <source> in <region> by <user> at <time>. Import it into Terraform or revert it before the next apply.\""
  }
}

data "aws_iam_policy_document" "allow_eventbridge_publish" {
  statement {
    sid       = "AllowEventBridgePublish"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.console_changes.arn]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_cloudwatch_event_rule.console_changes.arn]
    }
  }
}

resource "aws_sns_topic_policy" "console_changes" {
  arn    = aws_sns_topic.console_changes.arn
  policy = data.aws_iam_policy_document.allow_eventbridge_publish.json
}

output "topic_arn" {
  description = "ARN of the SNS topic that receives console change alerts."
  value       = aws_sns_topic.console_changes.arn
}

output "rule_arn" {
  description = "ARN of the EventBridge rule that matches console changes."
  value       = aws_cloudwatch_event_rule.console_changes.arn
}

# Console Change Alerter

OpenTofu/Terraform module that emails the team when scaling or capacity settings are changed from the AWS console.

## Problem
During incidents, engineers scale production resources in the console because CI is too slow. The change is never written back to Terraform, so a later plan shows an unexplained diff or an apply reverts the emergency change. Nobody knows who changed what or why.

## Prerequisites
- `name_prefix`: prefix for the EventBridge rule and SNS topic names.
- `alert_emails`: list of email addresses that receive alerts. Each must confirm the SNS subscription.
- `watched_event_sources` (optional): CloudTrail event sources to watch.
- `watched_event_names` (optional): API call names treated as capacity changes.
- `tags` (optional): tags for created resources.
- AWS provider `>= 5.0`, configured by the caller. OpenTofu or Terraform `>= 1.5`.
- Deploy rights: `events:PutRule`, `events:PutTargets`, `events:TagResource`, `sns:CreateTopic`, `sns:Subscribe`, `sns:SetTopicAttributes`, `sns:TagResource`, and the matching delete and describe actions.
- The rule is regional. Call the module once per region with production resources, using a provider alias.

## Usage
```hcl
module "console_change_alerter" {
  source       = "./terraform/monitoring/console-change-alerter"
  name_prefix  = "prod"
  alert_emails = ["<team-mailbox>"]
}
```

```sh
tofu init
tofu plan
tofu apply
```

Pair it with two practices that live outside this module:
- Put `lifecycle { ignore_changes = [desired_capacity] }` (or `desired_size` on node groups) so emergency scaling is not drift.
- Run `tofu plan -detailed-exitcode` on a schedule in CI and report exit code 2.

## Unverified
- The EventBridge pattern key `detail.sessionCredentialFromConsole` is based on the CloudTrail record field of the same name. Confirm it matches a real console event in your account before relying on the alerts.

## Outputs
- `topic_arn`: SNS topic receiving alerts.
- `rule_arn`: EventBridge rule matching console changes.

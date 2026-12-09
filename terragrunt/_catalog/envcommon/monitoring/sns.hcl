terraform {
  source = "tfr:///terraform-aws-modules/sns/aws//.?version=7.2.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "data" {
  config_path = "${get_terragrunt_dir()}/../../data"

  mock_outputs = {
    account_id = "000000000000"
    region     = "us-east-1"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name = "${local.env.prefix}-alerts"

  subscriptions = {
    for index, email in local.env.alert_emails : "email-${index}" => {
      protocol = "email"
      endpoint = email
    }
  }

  enable_default_topic_policy = true

  topic_policy_statements = {
    CloudWatchAlarms = {
      actions    = ["sns:Publish"]
      principals = [{ type = "Service", identifiers = ["cloudwatch.amazonaws.com"] }]
      condition = [{
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [dependency.data.outputs.account_id]
      }]
    }
    EventBridge = {
      actions    = ["sns:Publish"]
      principals = [{ type = "Service", identifiers = ["events.amazonaws.com"] }]
      condition = [{
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [dependency.data.outputs.account_id]
      }]
    }
    Ses = {
      actions    = ["sns:Publish"]
      principals = [{ type = "Service", identifiers = ["ses.amazonaws.com"] }]
      condition = [{
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [dependency.data.outputs.account_id]
      }]
    }
  }
}

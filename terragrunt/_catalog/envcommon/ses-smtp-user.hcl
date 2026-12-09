terraform {
  source = "tfr:///terraform-aws-modules/iam/aws//modules/iam-user?version=6.12.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "ses" {
  config_path = "${get_terragrunt_dir()}/../ses"

  mock_outputs = {
    identity_arn          = "arn:aws:ses:us-east-1:000000000000:identity/mock.example.com"
    configuration_set_arn = "arn:aws:ses:us-east-1:000000000000:configuration-set/mock"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name                 = "${local.env.prefix}-ses-smtp"
  create_login_profile = false
  create_access_key    = false
  force_destroy        = true
  create_inline_policy = true

  inline_policy_permissions = {
    SendMail = {
      actions   = ["ses:SendRawEmail"]
      resources = [dependency.ses.outputs.identity_arn, dependency.ses.outputs.configuration_set_arn]
      condition = [{
        test     = "StringLike"
        variable = "ses:FromAddress"
        values   = ["*@${local.env.web_domain}"]
      }]
    }
  }
}

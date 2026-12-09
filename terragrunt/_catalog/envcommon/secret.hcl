terraform {
  source = "tfr:///terraform-aws-modules/secrets-manager/aws//.?version=2.2.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

inputs = {
  recovery_window_in_days = local.env.secrets_recovery_window_days
  create_secret_version   = true
  ignore_secret_changes   = true
}

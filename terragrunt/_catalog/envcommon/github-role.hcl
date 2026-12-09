terraform {
  source = "tfr:///terraform-aws-modules/iam/aws//modules/iam-role?version=6.12.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependencies {
  paths = ["${get_terragrunt_dir()}/../github-oidc-provider"]
}

inputs = {
  use_name_prefix      = false
  enable_github_oidc   = true
  max_session_duration = 3600
  create_inline_policy = true
}
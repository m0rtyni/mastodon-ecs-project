locals {
  project_vars     = read_terragrunt_config(find_in_parent_folders("project.hcl")).locals
  environment_vars = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals

  account_id   = local.project_vars.aws_account_id
  aws_region   = local.project_vars.aws_region
  state_bucket = "${local.project_vars.project_short}-${local.account_id}-tfstate"
  tags         = local.environment_vars.tags
}

remote_state {
  backend = "s3"
  config = {
    bucket       = local.state_bucket
    key          = "${path_relative_to_include()}/terraform.tfstate"
    region       = local.aws_region
    encrypt      = true
    use_lockfile = true
  }
  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }
}

generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<EOF
provider "aws" {
  region              = "${local.aws_region}"
  allowed_account_ids = ["${local.account_id}"]

  default_tags {
    tags = ${jsonencode(local.tags)}
  }
}
EOF
}

terraform {
  extra_arguments "retry_lock" {
    commands  = get_terraform_commands_that_need_locking()
    arguments = ["-lock-timeout=10m"]
  }
}

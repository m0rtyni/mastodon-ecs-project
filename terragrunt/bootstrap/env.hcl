locals {
  project_vars = read_terragrunt_config(find_in_parent_folders("project.hcl")).locals

  environment = { name = "shared", short = "shared" }
  prefix      = "${local.project_vars.project_short}-${local.environment.short}"

  tags = {
    Project     = local.project_vars.project
    Environment = local.environment.name
    Owner       = local.project_vars.owner
    ManagedBy   = "Terragrunt"
  }

  account_id   = local.project_vars.aws_account_id
  aws_region   = local.project_vars.aws_region
  state_bucket = "${local.project_vars.project_short}-${local.project_vars.aws_account_id}-tfstate"

  github_repository      = local.project_vars.github_repository
  github_oidc_repository = local.project_vars.github_oidc_repository
  root_domain            = local.project_vars.root_domain
  alert_emails           = local.project_vars.alert_emails
  budget_usd             = local.project_vars.monthly_budget_usd

  ecr_repository_names = {
    mastodon  = "${local.project_vars.project_short}-mastodon"
    streaming = "${local.project_vars.project_short}-mastodon-streaming"
  }
}

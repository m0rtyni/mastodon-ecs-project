include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/github-role.hcl"
  expose = true
}

locals {
  env = include.envcommon.locals.env
  ps  = local.env.project_vars.project_short
}

inputs = {
  name        = "${local.ps}-gha-apply-prod"
  description = "GitHub Actions terragrunt apply for the prod environment"

  oidc_subjects = [
    "repo:${local.env.github_repository}:environment:prod",
  ]

  create_inline_policy = false
  
  policies = {
    AdministratorAccess = "arn:aws:iam::aws:policy/AdministratorAccess"
  }
}

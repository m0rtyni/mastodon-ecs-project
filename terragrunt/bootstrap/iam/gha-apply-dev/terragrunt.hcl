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
  name        = "${local.ps}-gha-apply-dev"
  description = "GitHub Actions terragrunt apply for the dev environment"

  oidc_subjects = [
    "repo:${local.env.github_repository}:environment:dev",
  ]

  create_inline_policy = false
  
  policies = {
    AdministratorAccess = "arn:aws:iam::aws:policy/AdministratorAccess"
  }
}

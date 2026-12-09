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
  name        = "${local.ps}-gha-plan"
  description = "GitHub Actions terragrunt plan, read-only plus state access"

  oidc_subjects = [
    "repo:${local.env.github_repository}:pull_request",
    "repo:${local.env.github_repository}:ref:refs/heads/main",
  ]

  policies = {
    ReadOnlyAccess = "arn:aws:iam::aws:policy/ReadOnlyAccess"
  }

  inline_policy_permissions = {
    StateObjects = {
      actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
      resources = ["arn:aws:s3:::${local.env.state_bucket}/*"]
    }
    StateBucket = {
      actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
      resources = ["arn:aws:s3:::${local.env.state_bucket}"]
    }
    ReadSecretVersionsForRefresh = {
      actions   = ["secretsmanager:GetSecretValue"]
      resources = ["arn:aws:secretsmanager:${local.env.aws_region}:${local.env.account_id}:secret:${local.ps}/*"]
    }
  }
}

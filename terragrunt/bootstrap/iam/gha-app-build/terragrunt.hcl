include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/github-role.hcl"
  expose = true
}

locals {
  env      = include.envcommon.locals.env
  ps       = local.env.project_vars.project_short
  ecr_arns = ["arn:aws:ecr:${local.env.aws_region}:${local.env.account_id}:repository/${local.ps}-mastodon", "arn:aws:ecr:${local.env.aws_region}:${local.env.account_id}:repository/${local.ps}-mastodon-streaming"]
}

inputs = {
  name        = "${local.ps}-gha-app-build"
  description = "GitHub Actions image build, pushes to ECR from main"

  oidc_subjects = [
    "repo:${local.env.github_repository}:ref:refs/heads/main",
  ]

  inline_policy_permissions = {
    EcrAuth = {
      actions   = ["ecr:GetAuthorizationToken"]
      resources = ["*"]
    }
    EcrPush = {
      actions = [
        "ecr:BatchCheckLayerAvailability",
        "ecr:BatchGetImage",
        "ecr:CompleteLayerUpload",
        "ecr:DescribeImageScanFindings",
        "ecr:DescribeImages",
        "ecr:DescribeRepositories",
        "ecr:GetDownloadUrlForLayer",
        "ecr:InitiateLayerUpload",
        "ecr:PutImage",
        "ecr:UploadLayerPart",
      ]
      resources = local.ecr_arns
    }
  }
}

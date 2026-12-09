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
  prefix   = "${local.ps}-prod-${local.env.project_vars.region_short}"
  region   = local.env.aws_region
  account  = local.env.account_id
  ecr_arns = ["arn:aws:ecr:${local.region}:${local.account}:repository/${local.ps}-mastodon", "arn:aws:ecr:${local.region}:${local.account}:repository/${local.ps}-mastodon-streaming"]
}

inputs = {
  name        = "${local.ps}-gha-app-deploy-prod"
  description = "GitHub Actions application deployment to the prod environment"

  oidc_subjects = [
    "repo:${local.env.github_oidc_repository}:environment:prod",
  ]

  inline_policy_permissions = {
    EcrAuth = {
      actions   = ["ecr:GetAuthorizationToken"]
      resources = ["*"]
    }
    EcrRead = {
      actions   = ["ecr:BatchGetImage", "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer"]
      resources = local.ecr_arns
    }
    EcsTaskDefinitions = {
      actions   = ["ecs:DescribeTaskDefinition", "ecs:ListTaskDefinitions", "ecs:RegisterTaskDefinition"]
      resources = ["*"]
    }
    EcsServices = {
      actions = ["ecs:DescribeServices", "ecs:UpdateService"]
      resources = [
        "arn:aws:ecs:${local.region}:${local.account}:service/${local.prefix}-ecs/*",
      ]
    }
    EcsAutoScalingRead = {
      actions   = ["application-autoscaling:DescribeScalableTargets"]
      resources = ["*"]
    }
    EcsAutoScalingUpdate = {
      actions   = ["application-autoscaling:RegisterScalableTarget"]
      resources = ["arn:aws:application-autoscaling:${local.region}:${local.account}:scalable-target/*"]
      condition = [{
        test     = "StringEquals"
        variable = "application-autoscaling:service-namespace"
        values   = ["ecs"]
      }]
    }
    EcsCluster = {
      actions = ["ecs:DescribeClusters", "ecs:ListTasks", "ecs:DescribeTasks", "ecs:StopTask"]
      resources = [
        "arn:aws:ecs:${local.region}:${local.account}:cluster/${local.prefix}-ecs",
        "arn:aws:ecs:${local.region}:${local.account}:task/${local.prefix}-ecs/*",
      ]
    }
    EcsRunTask = {
      actions   = ["ecs:RunTask"]
      resources = ["arn:aws:ecs:${local.region}:${local.account}:task-definition/${local.prefix}-*:*"]
      condition = [{
        test     = "ArnEquals"
        variable = "ecs:cluster"
        values   = ["arn:aws:ecs:${local.region}:${local.account}:cluster/${local.prefix}-ecs"]
      }]
    }
    PassTaskRoles = {
      actions   = ["iam:PassRole"]
      resources = ["arn:aws:iam::${local.account}:role/${local.prefix}-*"]
      condition = [{
        test     = "StringEquals"
        variable = "iam:PassedToService"
        values   = ["ecs-tasks.amazonaws.com"]
      }]
    }
    ReadTaskLogs = {
      actions   = ["logs:DescribeLogStreams", "logs:FilterLogEvents", "logs:GetLogEvents"]
      resources = ["arn:aws:logs:${local.region}:${local.account}:log-group:/ecs/${local.prefix}/*:*"]
    }
    DeployState = {
      actions   = ["ssm:GetParameter", "ssm:PutParameter"]
      resources = ["arn:aws:ssm:${local.region}:${local.account}:parameter/${local.ps}/prod/deploy/*"]
    }
  }
}

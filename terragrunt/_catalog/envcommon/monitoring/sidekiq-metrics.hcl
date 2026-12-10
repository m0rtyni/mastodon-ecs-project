terraform {
  source = "tfr:///terraform-aws-modules/lambda/aws//.?version=8.13.3"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "data" {
  config_path = "${get_terragrunt_dir()}/../../data"

  mock_outputs = {
    account_id = "000000000000"
    region     = "us-east-1"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "destroy"]
}

dependency "vpc" {
  config_path = "${get_terragrunt_dir()}/../../vpc"

  mock_outputs = {
    private_subnets = ["subnet-00000000", "subnet-00000001"]
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "destroy"]
}

dependency "lambda_sg" {
  config_path = "${get_terragrunt_dir()}/sg"

  mock_outputs = {
    id = "sg-00000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "destroy"]
}

dependency "redis" {
  config_path = "${get_terragrunt_dir()}/../../redis"

  mock_outputs = {
    replication_group_primary_endpoint_address = "masto-mock-redis.000000.use1.cache.amazonaws.com"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "destroy"]
}

inputs = {
  function_name                             = "${local.env.prefix}-sidekiq-metrics"
  description                               = "Publishes Sidekiq queue size and latency to CloudWatch"
  handler                                   = "handler.handler"
  runtime                                   = "python3.13"
  architectures                             = ["arm64"]
  timeout                                   = 20
  memory_size                               = 128
  source_path                               = jsonencode("${get_repo_root()}/lambda/sidekiq-metrics")
  publish                                   = false
  create_current_version_allowed_triggers   = false
  create_current_version_async_event_config = false

  create_async_event_config = true
  maximum_retry_attempts    = 0

  vpc_subnet_ids         = dependency.vpc.outputs.private_subnets
  vpc_security_group_ids = [dependency.lambda_sg.outputs.id]
  attach_network_policy  = true

  environment_variables = {
    REDIS_HOST       = dependency.redis.outputs.replication_group_primary_endpoint_address
    REDIS_PORT       = "6379"
    ENVIRONMENT      = local.env.environment.name
    METRIC_NAMESPACE = "Mastodon/Sidekiq"
  }

  cloudwatch_logs_retention_in_days = local.env.log_retention_days

  attach_policy_statements = true
  policy_statements = {
    put_metric_data = {
      effect    = "Allow"
      actions   = ["cloudwatch:PutMetricData"]
      resources = ["*"]
      condition = [{
        test     = "StringEquals"
        variable = "cloudwatch:namespace"
        values   = ["Mastodon/Sidekiq"]
      }]
    }
  }

  allowed_triggers = {
    schedule = {
      principal  = "events.amazonaws.com"
      source_arn = "arn:aws:events:${dependency.data.outputs.region}:${dependency.data.outputs.account_id}:rule/${local.env.prefix}-sidekiq-metrics-schedule"
    }
  }
}

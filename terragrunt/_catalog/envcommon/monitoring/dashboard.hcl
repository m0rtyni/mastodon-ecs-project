terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/modules/cloudwatch-dashboard"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "alb" {
  config_path = "${get_terragrunt_dir()}/../../alb"

  mock_outputs = {
    arn_suffix = "app/masto-mock-alb/0000000000000000"
    target_groups = {
      web       = { arn_suffix = "targetgroup/masto-mock-web/0000000000000000" }
      streaming = { arn_suffix = "targetgroup/masto-mock-streaming/0000000000000000" }
    }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "rds" {
  config_path = "${get_terragrunt_dir()}/../../rds"

  mock_outputs = {
    db_instance_identifier = "masto-mock-postgres"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "redis" {
  config_path = "${get_terragrunt_dir()}/../../redis"

  mock_outputs = {
    replication_group_id = "masto-mock-redis"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "cloudfront" {
  config_path = "${get_terragrunt_dir()}/../../media/cloudfront"

  mock_outputs = {
    cloudfront_distribution_id = "E000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name         = "${local.env.prefix}-overview"
  environment  = local.env.environment.name
  cluster_name = "${local.env.prefix}-ecs"

  service_names = {
    web               = "${local.env.prefix}-web"
    streaming         = "${local.env.prefix}-streaming"
    sidekiq           = "${local.env.prefix}-sidekiq"
    sidekiq_scheduler = "${local.env.prefix}-sidekiq-scheduler"
  }

  alb_arn_suffix = dependency.alb.outputs.arn_suffix
  target_group_arn_suffixes = {
    web       = dependency.alb.outputs.target_groups["web"].arn_suffix
    streaming = dependency.alb.outputs.target_groups["streaming"].arn_suffix
  }

  capacity_provider_names = {
    ondemand = "${local.env.prefix}-ondemand"
    spot     = "${local.env.prefix}-spot"
  }
  autoscaling_group_names = {
    ondemand = "${local.env.prefix}-ecs-ondemand"
    spot     = "${local.env.prefix}-ecs-spot"
  }

  rds_instance_identifier = dependency.rds.outputs.db_instance_identifier
  redis_node_ids          = [for node in range(local.env.redis.num_cache_clusters) : format("%s-%03d", dependency.redis.outputs.replication_group_id, node + 1)]

  cloudfront_distribution_id = dependency.cloudfront.outputs.cloudfront_distribution_id
  cloudfront_metrics_region  = "us-east-1"

  sidekiq_queues = ["default", "push", "pull", "ingress", "mailers", "scheduler"]
}

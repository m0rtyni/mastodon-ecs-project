include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/security-group.hcl"
  expose = true
}

dependency "ecs_tasks" {
  config_path = "${dirname(find_in_parent_folders("env.hcl"))}/ecs/cluster/sg-tasks"

  mock_outputs = {
    id = "sg-00000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "lambda" {
  config_path = "${dirname(find_in_parent_folders("env.hcl"))}/monitoring/sidekiq-metrics/sg"

  mock_outputs = {
    id = "sg-00000001"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name        = "${include.envcommon.locals.env.prefix}-redis"
  description = "Redis access from Mastodon tasks and the metrics Lambda"

  ingress_rules = {
    tasks = {
      from_port                    = 6379
      to_port                      = 6379
      description                  = "Mastodon tasks to Redis"
      referenced_security_group_id = dependency.ecs_tasks.outputs.id
    }
    lambda = {
      from_port                    = 6379
      to_port                      = 6379
      description                  = "Sidekiq metrics Lambda to Redis"
      referenced_security_group_id = dependency.lambda.outputs.id
    }
  }
}

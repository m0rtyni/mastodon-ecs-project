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

inputs = {
  name        = "${include.envcommon.locals.env.prefix}-rds"
  description = "PostgreSQL access from Mastodon tasks"

  ingress_rules = {
    postgres = {
      from_port                    = 5432
      to_port                      = 5432
      description                  = "Mastodon tasks to PostgreSQL"
      referenced_security_group_id = dependency.ecs_tasks.outputs.id
    }
  }
}

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/security-group.hcl"
  expose = true
}

dependency "alb" {
  config_path = "${dirname(find_in_parent_folders("env.hcl"))}/alb"

  mock_outputs = {
    security_group_id = "sg-00000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name        = "${include.envcommon.locals.env.prefix}-ecs-tasks"
  description = "Mastodon ECS tasks (awsvpc ENIs)"

  ingress_rules = {
    web = {
      from_port                    = 3000
      to_port                      = 3000
      description                  = "ALB to Puma"
      referenced_security_group_id = dependency.alb.outputs.security_group_id
    }
    streaming = {
      from_port                    = 4000
      to_port                      = 4000
      description                  = "ALB to streaming"
      referenced_security_group_id = dependency.alb.outputs.security_group_id
    }
  }

  egress_rules = {
    all = {
      ip_protocol = "-1"
      description = "Outbound to data stores, SES, S3, ECR, federation"
      cidr_ipv4   = "0.0.0.0/0"
    }
  }
}

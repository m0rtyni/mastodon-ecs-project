terraform {
  source = "tfr:///terraform-aws-modules/ecs/aws//modules/cluster?version=7.8.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "asg_ondemand" {
  config_path = "${get_terragrunt_dir()}/../asg-ondemand"

  mock_outputs = {
    autoscaling_group_arn = "arn:aws:autoscaling:us-east-1:000000000000:autoScalingGroup:00000000-0000-0000-0000-000000000000:autoScalingGroupName/mock-ondemand"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "asg_spot" {
  config_path = "${get_terragrunt_dir()}/../asg-spot"

  mock_outputs = {
    autoscaling_group_arn = "arn:aws:autoscaling:us-east-1:000000000000:autoScalingGroup:11111111-1111-1111-1111-111111111111:autoScalingGroupName/mock-spot"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "secrets_app" {
  config_path = "${get_terragrunt_dir()}/../../secrets/app"

  mock_outputs = {
    secret_arn = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock-app-AbCdEf"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "secrets_smtp" {
  config_path = "${get_terragrunt_dir()}/../../secrets/smtp"

  mock_outputs = {
    secret_arn = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock-smtp-AbCdEf"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "rds" {
  config_path = "${get_terragrunt_dir()}/../../rds"

  mock_outputs = {
    db_instance_master_user_secret_arn = "arn:aws:secretsmanager:us-east-1:000000000000:secret:rds!db-mock-AbCdEf"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name = "${local.env.prefix}-ecs"

  setting = [
    {
      name  = "containerInsights"
      value = "enabled"
    }
  ]

  create_cloudwatch_log_group      = false
  create_infrastructure_iam_role   = false
  create_node_iam_instance_profile = false
  create_security_group            = false

  capacity_providers = {
    "${local.env.prefix}-ondemand" = {
      auto_scaling_group_provider = {
        auto_scaling_group_arn         = dependency.asg_ondemand.outputs.autoscaling_group_arn
        managed_draining               = "ENABLED"
        managed_termination_protection = "ENABLED"
        managed_scaling = {
          status                    = "ENABLED"
          target_capacity           = local.env.ecs_managed_scaling_target_capacity
          minimum_scaling_step_size = 1
          maximum_scaling_step_size = 2
          instance_warmup_period    = 120
        }
      }
    }
    "${local.env.prefix}-spot" = {
      auto_scaling_group_provider = {
        auto_scaling_group_arn         = dependency.asg_spot.outputs.autoscaling_group_arn
        managed_draining               = "ENABLED"
        managed_termination_protection = "ENABLED"
        managed_scaling = {
          status                    = "ENABLED"
          target_capacity           = local.env.ecs_managed_scaling_target_capacity
          minimum_scaling_step_size = 1
          maximum_scaling_step_size = 2
          instance_warmup_period    = 120
        }
      }
    }
  }

  default_capacity_provider_strategy = {
    "${local.env.prefix}-ondemand" = {
      weight = 1
      base   = 0
    }
  }

  create_task_exec_iam_role          = true
  task_exec_iam_role_name            = "${local.env.prefix}-ecs-task-exec"
  task_exec_iam_role_use_name_prefix = false
  task_exec_secret_arns = [
    dependency.secrets_app.outputs.secret_arn,
    dependency.secrets_smtp.outputs.secret_arn,
    dependency.rds.outputs.db_instance_master_user_secret_arn,
  ]
}

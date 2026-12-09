terraform {
  source = "tfr:///terraform-aws-modules/eventbridge/aws//.?version=4.4.1"
}

locals {
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  prefix  = local.env.prefix
  cluster = "${local.env.prefix}-ecs"
  runbook = "docs/runbook.md"
}

dependency "data" {
  config_path = "${get_terragrunt_dir()}/../../data"

  mock_outputs = {
    account_id = "000000000000"
    region     = "us-east-1"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "sns" {
  config_path = "${get_terragrunt_dir()}/../sns"

  mock_outputs = {
    topic_arn = "arn:aws:sns:us-east-1:000000000000:masto-mock-alerts"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "sidekiq_metrics" {
  config_path = "${get_terragrunt_dir()}/../sidekiq-metrics"

  mock_outputs = {
    lambda_function_arn = "arn:aws:lambda:us-east-1:000000000000:function:masto-mock-sidekiq-metrics"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  create_bus          = false
  bus_name            = "default"
  create_role         = false
  append_rule_postfix = false

  rules = {
    "${local.prefix}-sidekiq-metrics-schedule" = {
      description         = "Publishes Sidekiq queue metrics every minute"
      schedule_expression = "rate(1 minute)"
    }

    "${local.prefix}-spot-interruption" = {
      description = "Informational: EC2 Spot interruption warning. Runbook: ${local.runbook}#spot-interruption"
      event_pattern = jsonencode({
        source        = ["aws.ec2"]
        "detail-type" = ["EC2 Spot Instance Interruption Warning"]
      })
    }

    "${local.prefix}-ecs-task-stopped-unexpectedly" = {
      description = "ECS task stopped for a reason other than deployment, scale-in or user action. Runbook: ${local.runbook}#unexpected-task-termination"
      event_pattern = jsonencode({
        source        = ["aws.ecs"]
        "detail-type" = ["ECS Task State Change"]
        detail = {
          clusterArn = ["arn:aws:ecs:${dependency.data.outputs.region}:${dependency.data.outputs.account_id}:cluster/${local.cluster}"]
          lastStatus = ["STOPPED"]
          "$or" = [
            { stopCode = ["TaskFailedToStart", "EssentialContainerExited"] },
            { stoppedReason = [{ prefix = "Task failed" }] },
          ]
        }
      })
    }

    "${local.prefix}-ecs-deployment-failed" = {
      description = "ECS deployment failed, circuit breaker may have rolled back. Runbook: ${local.runbook}#deployment-failed-rollback"
      event_pattern = jsonencode({
        source        = ["aws.ecs"]
        "detail-type" = ["ECS Deployment State Change"]
        resources     = [{ prefix = "arn:aws:ecs:${dependency.data.outputs.region}:${dependency.data.outputs.account_id}:service/${local.cluster}/" }]
        detail = {
          eventName = ["SERVICE_DEPLOYMENT_FAILED"]
        }
      })
    }

    "${local.prefix}-ecs-service-action-warning" = {
      description = "ECS service action warnings such as task placement failures. Runbook: ${local.runbook}#tasks-stuck-pending"
      event_pattern = jsonencode({
        source        = ["aws.ecs"]
        "detail-type" = ["ECS Service Action"]
        resources     = [{ prefix = "arn:aws:ecs:${dependency.data.outputs.region}:${dependency.data.outputs.account_id}:service/${local.cluster}/" }]
        detail = {
          eventType = ["WARN", "ERROR"]
        }
      })
    }
  }

  targets = {
    "${local.prefix}-sidekiq-metrics-schedule" = [
      {
        name = "${local.prefix}-sidekiq-metrics"
        arn  = dependency.sidekiq_metrics.outputs.lambda_function_arn
      },
    ]

    "${local.prefix}-spot-interruption" = [
      {
        name = "${local.prefix}-spot-interruption-sns"
        arn  = dependency.sns.outputs.topic_arn
        input_transformer = {
          input_paths = {
            instance = "$.detail.instance-id"
            action   = "$.detail.instance-action"
            time     = "$.time"
          }
          input_template = "\"[${local.env.environment.name}] Spot interruption warning for instance <instance>, action <action>, at <time>. Informational: ECS managed instance draining moves the tasks. Runbook: ${local.runbook}#spot-interruption\""
        }
      },
    ]

    "${local.prefix}-ecs-task-stopped-unexpectedly" = [
      {
        name = "${local.prefix}-ecs-task-stopped-sns"
        arn  = dependency.sns.outputs.topic_arn
        input_transformer = {
          input_paths = {
            group  = "$.detail.group"
            code   = "$.detail.stopCode"
            reason = "$.detail.stoppedReason"
            task   = "$.detail.taskArn"
            time   = "$.time"
          }
          input_template = "\"[${local.env.environment.name}] ECS task stopped unexpectedly at <time>. Group: <group>. Stop code: <code>. Reason: <reason>. Task: <task>. Runbook: ${local.runbook}#unexpected-task-termination\""
        }
      },
    ]

    "${local.prefix}-ecs-deployment-failed" = [
      {
        name = "${local.prefix}-ecs-deployment-failed-sns"
        arn  = dependency.sns.outputs.topic_arn
        input_transformer = {
          input_paths = {
            event    = "$.detail.eventName"
            reason   = "$.detail.reason"
            resource = "$.resources[0]"
            time     = "$.time"
          }
          input_template = "\"[${local.env.environment.name}] ECS deployment event <event> at <time> for <resource>. Reason: <reason>. If the circuit breaker is enabled the service rolled back to the previous task definition. Runbook: ${local.runbook}#deployment-failed-rollback\""
        }
      },
    ]

    "${local.prefix}-ecs-service-action-warning" = [
      {
        name = "${local.prefix}-ecs-service-action-sns"
        arn  = dependency.sns.outputs.topic_arn
        input_transformer = {
          input_paths = {
            event    = "$.detail.eventName"
            type     = "$.detail.eventType"
            resource = "$.resources[0]"
            time     = "$.time"
          }
          input_template = "\"[${local.env.environment.name}] ECS service action <type>/<event> at <time> for <resource>. Runbook: ${local.runbook}#tasks-stuck-pending\""
        }
      },
    ]
  }
}

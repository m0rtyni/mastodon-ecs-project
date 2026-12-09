terraform {
  source = "tfr:///terraform-aws-modules/cloudwatch/aws//wrappers/metric-alarm?version=6.0.0"
}

locals {
  env        = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  prefix     = local.env.prefix
  cluster    = "${local.env.prefix}-ecs"
  thresholds = local.env.alarm_thresholds
  services   = ["web", "streaming", "sidekiq", "sidekiq-scheduler"]
  runbook    = "docs/runbook.md"
}

dependency "sns" {
  config_path = "${get_terragrunt_dir()}/../sns"

  mock_outputs = {
    topic_arn = "arn:aws:sns:us-east-1:000000000000:masto-mock-alerts"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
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

inputs = {
  defaults = {
    actions_enabled = true
    alarm_actions   = [dependency.sns.outputs.topic_arn]
    ok_actions      = [dependency.sns.outputs.topic_arn]
  }

  items = merge(
    {
      "alb-5xx-rate" = {
        alarm_name          = "${local.prefix}-alb-5xx-rate"
        alarm_description   = "Share of ALB requests answered with 5xx is above ${local.thresholds.alb_5xx_rate_percent}%. Runbook: ${local.runbook}#alb-5xx-errors"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 3
        datapoints_to_alarm = 2
        threshold           = local.thresholds.alb_5xx_rate_percent
        treat_missing_data  = "notBreaching"
        metric_query = [
          {
            id          = "m1"
            return_data = false
            metric = [{
              metric_name = "HTTPCode_Target_5XX_Count"
              namespace   = "AWS/ApplicationELB"
              period      = 300
              stat        = "Sum"
              dimensions  = { LoadBalancer = dependency.alb.outputs.arn_suffix }
            }]
          },
          {
            id          = "m2"
            return_data = false
            metric = [{
              metric_name = "HTTPCode_ELB_5XX_Count"
              namespace   = "AWS/ApplicationELB"
              period      = 300
              stat        = "Sum"
              dimensions  = { LoadBalancer = dependency.alb.outputs.arn_suffix }
            }]
          },
          {
            id          = "m3"
            return_data = false
            metric = [{
              metric_name = "RequestCount"
              namespace   = "AWS/ApplicationELB"
              period      = 300
              stat        = "Sum"
              dimensions  = { LoadBalancer = dependency.alb.outputs.arn_suffix }
            }]
          },
          {
            id          = "e1"
            label       = "5xx rate (%)"
            expression  = "IF(m3 > 0, 100 * (FILL(m1, 0) + FILL(m2, 0)) / m3, 0)"
            return_data = true
          },
        ]
      }

      "alb-web-p95-latency" = {
        alarm_name          = "${local.prefix}-alb-web-p95-latency"
        alarm_description   = "p95 TargetResponseTime of the web target group is above ${local.thresholds.alb_p95_latency_seconds}s. Runbook: ${local.runbook}#alb-high-latency"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 3
        datapoints_to_alarm = 3
        threshold           = local.thresholds.alb_p95_latency_seconds
        treat_missing_data  = "notBreaching"
        namespace           = "AWS/ApplicationELB"
        metric_name         = "TargetResponseTime"
        extended_statistic  = "p95"
        period              = 300
        dimensions = {
          LoadBalancer = dependency.alb.outputs.arn_suffix
          TargetGroup  = dependency.alb.outputs.target_groups["web"].arn_suffix
        }
      }
    },

    {
      for group in ["web", "streaming"] : "alb-${group}-unhealthy-hosts" => {
        alarm_name          = "${local.prefix}-alb-${group}-unhealthy-hosts"
        alarm_description   = "Target group ${group} has unhealthy targets. Runbook: ${local.runbook}#unhealthy-targets"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 3
        datapoints_to_alarm = 3
        threshold           = 0
        treat_missing_data  = "notBreaching"
        namespace           = "AWS/ApplicationELB"
        metric_name         = "UnHealthyHostCount"
        statistic           = "Maximum"
        period              = 60
        dimensions = {
          LoadBalancer = dependency.alb.outputs.arn_suffix
          TargetGroup  = dependency.alb.outputs.target_groups[group].arn_suffix
        }
      }
    },

    {
      for service in local.services : "ecs-${service}-running-below-desired" => {
        alarm_name          = "${local.prefix}-ecs-${service}-running-below-desired"
        alarm_description   = "Service ${service} runs fewer tasks than desired. Runbook: ${local.runbook}#tasks-below-desired"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 5
        datapoints_to_alarm = 5
        threshold           = 0
        treat_missing_data  = "breaching"
        metric_query = [
          {
            id          = "m1"
            return_data = false
            metric = [{
              metric_name = "RunningTaskCount"
              namespace   = "ECS/ContainerInsights"
              period      = 60
              stat        = "Average"
              dimensions  = { ClusterName = local.cluster, ServiceName = "${local.prefix}-${service}" }
            }]
          },
          {
            id          = "m2"
            return_data = false
            metric = [{
              metric_name = "DesiredTaskCount"
              namespace   = "ECS/ContainerInsights"
              period      = 60
              stat        = "Average"
              dimensions  = { ClusterName = local.cluster, ServiceName = "${local.prefix}-${service}" }
            }]
          },
          {
            id          = "e1"
            label       = "Missing tasks"
            expression  = "m2 - m1"
            return_data = true
          },
        ]
      }
    },

    {
      for service in local.services : "ecs-${service}-pending-tasks" => {
        alarm_name          = "${local.prefix}-ecs-${service}-pending-tasks"
        alarm_description   = "Service ${service} has had tasks stuck in PROVISIONING/PENDING for ${local.thresholds.pending_tasks_minutes} minutes, usually insufficient cluster capacity. Runbook: ${local.runbook}#tasks-stuck-pending"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = local.thresholds.pending_tasks_minutes
        datapoints_to_alarm = local.thresholds.pending_tasks_minutes
        threshold           = 0
        treat_missing_data  = "notBreaching"
        namespace           = "ECS/ContainerInsights"
        metric_name         = "PendingTaskCount"
        statistic           = "Maximum"
        period              = 60
        dimensions          = { ClusterName = local.cluster, ServiceName = "${local.prefix}-${service}" }
      }
    },

    {
      "ecs-sidekiq-scheduler-down" = {
        alarm_name          = "${local.prefix}-ecs-sidekiq-scheduler-down"
        alarm_description   = "No running sidekiq-scheduler task, scheduled Mastodon jobs are not executed. Runbook: ${local.runbook}#sidekiq-scheduler-down"
        comparison_operator = "LessThanThreshold"
        evaluation_periods  = 2
        datapoints_to_alarm = 2
        threshold           = 1
        treat_missing_data  = "breaching"
        namespace           = "ECS/ContainerInsights"
        metric_name         = "RunningTaskCount"
        statistic           = "Minimum"
        period              = 60
        dimensions          = { ClusterName = local.cluster, ServiceName = "${local.prefix}-sidekiq-scheduler" }
      }
    },

    {
      for queue, missing in { default = "breaching", push = "notBreaching" } : "sidekiq-${queue}-queue-latency" => {
        alarm_name                    = "${local.prefix}-sidekiq-${queue}-queue-latency"
        alarm_description             = "Sidekiq queue ${queue} latency is above ${local.thresholds.sidekiq_latency_seconds}s. Runbook: ${local.runbook}#sidekiq-queue-latency"
        comparison_operator           = "GreaterThanThreshold"
        evaluation_periods            = 5
        datapoints_to_alarm           = 5
        threshold                     = local.thresholds.sidekiq_latency_seconds
        treat_missing_data            = missing
        namespace                     = "Mastodon/Sidekiq"
        metric_name                   = "QueueLatency"
        statistic                     = "Maximum"
        period                        = 60
        dimensions                    = { Environment = local.env.environment.name, Queue = queue }
      }
    },

    {
      "sidekiq-metrics-lambda-errors" = {
        alarm_name          = "${local.prefix}-sidekiq-metrics-lambda-errors"
        alarm_description   = "The Lambda that publishes Sidekiq queue metrics is failing. Runbook: ${local.runbook}#sidekiq-metrics-lambda-failing"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 3
        datapoints_to_alarm = 3
        threshold           = 0
        treat_missing_data  = "notBreaching"
        namespace           = "AWS/Lambda"
        metric_name         = "Errors"
        statistic           = "Sum"
        period              = 60
        dimensions          = { FunctionName = "${local.prefix}-sidekiq-metrics" }
      }
    },

    {
      for node in range(local.env.redis.num_cache_clusters) : "redis-${format("%03d", node + 1)}-memory" => {
        alarm_name          = "${local.prefix}-redis-${format("%03d", node + 1)}-memory"
        alarm_description   = "Redis node memory usage is above ${local.thresholds.redis_memory_percent}%. Runbook: ${local.runbook}#redis-memory-or-evictions"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 3
        datapoints_to_alarm = 3
        threshold           = local.thresholds.redis_memory_percent
        treat_missing_data  = "missing"
        namespace           = "AWS/ElastiCache"
        metric_name         = "DatabaseMemoryUsagePercentage"
        statistic           = "Average"
        period              = 300
        dimensions          = { CacheClusterId = format("%s-%03d", dependency.redis.outputs.replication_group_id, node + 1) }
      }
    },

    {
      for node in range(local.env.redis.num_cache_clusters) : "redis-${format("%03d", node + 1)}-evictions" => {
        alarm_name          = "${local.prefix}-redis-${format("%03d", node + 1)}-evictions"
        alarm_description   = "Redis evicts keys, Sidekiq jobs may be lost. Runbook: ${local.runbook}#redis-memory-or-evictions"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 1
        datapoints_to_alarm = 1
        threshold           = 0
        treat_missing_data  = "notBreaching"
        namespace           = "AWS/ElastiCache"
        metric_name         = "Evictions"
        statistic           = "Sum"
        period              = 300
        dimensions          = { CacheClusterId = format("%s-%03d", dependency.redis.outputs.replication_group_id, node + 1) }
      }
    },

    {
      "rds-cpu" = {
        alarm_name          = "${local.prefix}-rds-cpu"
        alarm_description   = "RDS CPU is above ${local.thresholds.rds_cpu_percent}%. Runbook: ${local.runbook}#rds-cpu"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 3
        datapoints_to_alarm = 3
        threshold           = local.thresholds.rds_cpu_percent
        treat_missing_data  = "missing"
        namespace           = "AWS/RDS"
        metric_name         = "CPUUtilization"
        statistic           = "Average"
        period              = 300
        dimensions          = { DBInstanceIdentifier = dependency.rds.outputs.db_instance_identifier }
      }

      "rds-free-storage" = {
        alarm_name          = "${local.prefix}-rds-free-storage"
        alarm_description   = "RDS free storage is below the threshold. Runbook: ${local.runbook}#rds-free-storage"
        comparison_operator = "LessThanThreshold"
        evaluation_periods  = 2
        datapoints_to_alarm = 2
        threshold           = local.thresholds.rds_free_storage_bytes
        treat_missing_data  = "missing"
        namespace           = "AWS/RDS"
        metric_name         = "FreeStorageSpace"
        statistic           = "Minimum"
        period              = 300
        dimensions          = { DBInstanceIdentifier = dependency.rds.outputs.db_instance_identifier }
      }

      "rds-connections" = {
        alarm_name          = "${local.prefix}-rds-connections"
        alarm_description   = "RDS connection count is above ${local.env.rds.connections_alarm}. Runbook: ${local.runbook}#rds-connections"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 2
        datapoints_to_alarm = 2
        threshold           = local.env.rds.connections_alarm
        treat_missing_data  = "missing"
        namespace           = "AWS/RDS"
        metric_name         = "DatabaseConnections"
        statistic           = "Maximum"
        period              = 300
        dimensions          = { DBInstanceIdentifier = dependency.rds.outputs.db_instance_identifier }
      }
    },

    {
      for metric, threshold in {
        BounceRate    = local.thresholds.ses_bounce_rate
        ComplaintRate = local.thresholds.ses_complaint_rate
        } : "ses-${lower(metric)}" => {
        alarm_name          = "${local.prefix}-ses-${lower(metric)}"
        alarm_description   = "SES ${metric} is above ${threshold}, sending may be paused by AWS. Runbook: ${local.runbook}#ses-reputation"
        comparison_operator = "GreaterThanThreshold"
        evaluation_periods  = 1
        datapoints_to_alarm = 1
        threshold           = threshold
        treat_missing_data  = "notBreaching"
        namespace           = "AWS/SES"
        metric_name         = "Reputation.${metric}"
        statistic           = "Maximum"
        period              = 900
      }
    },
  )
}

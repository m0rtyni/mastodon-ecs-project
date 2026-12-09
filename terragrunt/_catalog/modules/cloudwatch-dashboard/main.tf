data "aws_region" "current" {}

locals {
  region = data.aws_region.current.region

  alb_dimensions = ["LoadBalancer", var.alb_arn_suffix]

  web_target_group = var.target_group_arn_suffixes[var.primary_target_group_key]

  traffic = [
    { type = "text", x = 0, y = 0, width = 24, height = 1, properties = { markdown = "# Traffic - ALB" } },
    {
      type = "metric", x = 0, y = 1, width = 12, height = 6
      properties = {
        title   = "Requests and 4xx/5xx errors"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Sum"
        metrics = [
          ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix, { label = "Requests" }],
          ["AWS/ApplicationELB", "HTTPCode_Target_4XX_Count", "LoadBalancer", var.alb_arn_suffix, { label = "Target 4xx" }],
          ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", var.alb_arn_suffix, { label = "Target 5xx" }],
          ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", var.alb_arn_suffix, { label = "ELB 5xx" }],
        ]
      }
    },
    {
      type = "metric", x = 12, y = 1, width = 12, height = 6
      properties = {
        title   = "Target response time (web) p50 / p95 / p99"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        metrics = [
          ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", local.web_target_group, { stat = "p50", label = "p50" }],
          ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", local.web_target_group, { stat = "p95", label = "p95" }],
          ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", local.web_target_group, { stat = "p99", label = "p99" }],
        ]
      }
    },
    {
      type = "metric", x = 0, y = 7, width = 8, height = 6
      properties = {
        title   = "Active and new connections (includes streaming)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Sum"
        metrics = [
          ["AWS/ApplicationELB", "ActiveConnectionCount", "LoadBalancer", var.alb_arn_suffix, { label = "Active" }],
          ["AWS/ApplicationELB", "NewConnectionCount", "LoadBalancer", var.alb_arn_suffix, { label = "New" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 7, width = 8, height = 6
      properties = {
        title   = "Consumed LCUs"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Sum"
        metrics = [
          ["AWS/ApplicationELB", "ConsumedLCUs", "LoadBalancer", var.alb_arn_suffix, { label = "LCUs" }],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 7, width = 8, height = 6
      properties = {
        title   = "Healthy / unhealthy hosts"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Maximum"
        metrics = concat(
          [for key, suffix in var.target_group_arn_suffixes : ["AWS/ApplicationELB", "HealthyHostCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", suffix, { label = "${key} healthy" }]],
          [for key, suffix in var.target_group_arn_suffixes : ["AWS/ApplicationELB", "UnHealthyHostCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", suffix, { label = "${key} unhealthy" }]],
        )
      }
    },
  ]

  ecs = [
    { type = "text", x = 0, y = 13, width = 24, height = 1, properties = { markdown = "# ECS services" } },
    {
      type = "metric", x = 0, y = 14, width = 12, height = 6
      properties = {
        title   = "Running vs desired tasks"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Average"
        metrics = concat([
          for key, service in var.service_names : [
            ["ECS/ContainerInsights", "RunningTaskCount", "ClusterName", var.cluster_name, "ServiceName", service, { label = "${key} running" }],
            ["ECS/ContainerInsights", "DesiredTaskCount", "ClusterName", var.cluster_name, "ServiceName", service, { label = "${key} desired" }],
          ]
        ]...)
      }
    },
    {
      type = "metric", x = 12, y = 14, width = 12, height = 6
      properties = {
        title   = "Pending tasks"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Maximum"
        metrics = [
          for key, service in var.service_names : ["ECS/ContainerInsights", "PendingTaskCount", "ClusterName", var.cluster_name, "ServiceName", service, { label = key }]
        ]
      }
    },
    {
      type = "metric", x = 0, y = 20, width = 12, height = 6
      properties = {
        title   = "CPU utilization (% of reservation)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Average"
        metrics = [
          for key, service in var.service_names : ["AWS/ECS", "CPUUtilization", "ClusterName", var.cluster_name, "ServiceName", service, { label = key }]
        ]
      }
    },
    {
      type = "metric", x = 12, y = 20, width = 12, height = 6
      properties = {
        title   = "Memory utilization (% of reservation)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Average"
        metrics = [
          for key, service in var.service_names : ["AWS/ECS", "MemoryUtilization", "ClusterName", var.cluster_name, "ServiceName", service, { label = key }]
        ]
      }
    },
  ]

  capacity = [
    { type = "text", x = 0, y = 26, width = 24, height = 1, properties = { markdown = "# Capacity providers and autoscaling" } },
    {
      type = "metric", x = 0, y = 27, width = 8, height = 6
      properties = {
        title   = "CapacityProviderReservation"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Average"
        metrics = [
          for key, provider in var.capacity_provider_names : ["AWS/ECS/ManagedScaling", "CapacityProviderReservation", "ClusterName", var.cluster_name, "CapacityProviderName", provider, { label = key }]
        ]
      }
    },
    {
      type = "metric", x = 8, y = 27, width = 8, height = 6
      properties = {
        title   = "In-service instances (on-demand vs spot)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Average"
        metrics = [
          for key, group in var.autoscaling_group_names : ["AWS/AutoScaling", "GroupInServiceInstances", "AutoScalingGroupName", group, { label = key }]
        ]
      }
    },
    {
      type = "metric", x = 16, y = 27, width = 8, height = 6
      properties = {
        title   = "ASG desired capacity"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Average"
        metrics = [
          for key, group in var.autoscaling_group_names : ["AWS/AutoScaling", "GroupDesiredCapacity", "AutoScalingGroupName", group, { label = key }]
        ]
      }
    },
  ]

  sidekiq = [
    { type = "text", x = 0, y = 33, width = 24, height = 1, properties = { markdown = "# Sidekiq queues" } },
    {
      type = "metric", x = 0, y = 34, width = 12, height = 6
      properties = {
        title   = "Queue latency (seconds)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Maximum"
        metrics = [
          for queue in var.sidekiq_queues : [var.sidekiq_namespace, "QueueLatency", "Environment", var.environment, "Queue", queue, { label = queue }]
        ]
      }
    },
    {
      type = "metric", x = 12, y = 34, width = 12, height = 6
      properties = {
        title   = "Queue size (jobs)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 60
        stat    = "Maximum"
        metrics = [
          for queue in var.sidekiq_queues : [var.sidekiq_namespace, "QueueSize", "Environment", var.environment, "Queue", queue, { label = queue }]
        ]
      }
    },
  ]

  datastores = [
    { type = "text", x = 0, y = 40, width = 24, height = 1, properties = { markdown = "# RDS and Redis" } },
    {
      type = "metric", x = 0, y = 41, width = 8, height = 6
      properties = {
        title   = "RDS CPU and connections"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Average"
        metrics = [
          ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.rds_instance_identifier, { label = "CPU %" }],
          ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", var.rds_instance_identifier, { label = "Connections", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 41, width = 8, height = 6
      properties = {
        title   = "RDS free storage (bytes)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Minimum"
        metrics = [
          ["AWS/RDS", "FreeStorageSpace", "DBInstanceIdentifier", var.rds_instance_identifier, { label = "Free storage" }],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 41, width = 8, height = 6
      properties = {
        title   = "RDS IOPS and latency"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Average"
        metrics = [
          ["AWS/RDS", "ReadIOPS", "DBInstanceIdentifier", var.rds_instance_identifier, { label = "Read IOPS" }],
          ["AWS/RDS", "WriteIOPS", "DBInstanceIdentifier", var.rds_instance_identifier, { label = "Write IOPS" }],
          ["AWS/RDS", "ReadLatency", "DBInstanceIdentifier", var.rds_instance_identifier, { label = "Read latency (s)", yAxis = "right" }],
          ["AWS/RDS", "WriteLatency", "DBInstanceIdentifier", var.rds_instance_identifier, { label = "Write latency (s)", yAxis = "right" }],
        ]
      }
    },
    {
      type = "metric", x = 0, y = 47, width = 6, height = 6
      properties = {
        title   = "Redis memory usage (%)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Average"
        metrics = [
          for node in var.redis_node_ids : ["AWS/ElastiCache", "DatabaseMemoryUsagePercentage", "CacheClusterId", node, { label = node }]
        ]
      }
    },
    {
      type = "metric", x = 6, y = 47, width = 6, height = 6
      properties = {
        title   = "Redis evictions"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Sum"
        metrics = [
          for node in var.redis_node_ids : ["AWS/ElastiCache", "Evictions", "CacheClusterId", node, { label = node }]
        ]
      }
    },
    {
      type = "metric", x = 12, y = 47, width = 6, height = 6
      properties = {
        title   = "Redis connections"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Average"
        metrics = [
          for node in var.redis_node_ids : ["AWS/ElastiCache", "CurrConnections", "CacheClusterId", node, { label = node }]
        ]
      }
    },
    {
      type = "metric", x = 18, y = 47, width = 6, height = 6
      properties = {
        title   = "Redis CPU (%)"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Average"
        metrics = [
          for node in var.redis_node_ids : ["AWS/ElastiCache", "EngineCPUUtilization", "CacheClusterId", node, { label = node }]
        ]
      }
    },
  ]

  edge = [
    { type = "text", x = 0, y = 53, width = 24, height = 1, properties = { markdown = "# SES and CloudFront" } },
    {
      type = "metric", x = 0, y = 54, width = 8, height = 6
      properties = {
        title   = "SES sends, bounces, complaints"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Sum"
        metrics = [
          ["AWS/SES", "Send", { label = "Send" }],
          ["AWS/SES", "Bounce", { label = "Bounce" }],
          ["AWS/SES", "Complaint", { label = "Complaint" }],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 54, width = 8, height = 6
      properties = {
        title   = "SES reputation rates"
        region  = local.region
        view    = "timeSeries"
        stacked = false
        period  = 900
        stat    = "Maximum"
        metrics = [
          ["AWS/SES", "Reputation.BounceRate", { label = "Bounce rate" }],
          ["AWS/SES", "Reputation.ComplaintRate", { label = "Complaint rate" }],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 54, width = 8, height = 6
      properties = {
        title   = "CloudFront requests"
        region  = var.cloudfront_metrics_region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Sum"
        metrics = [
          ["AWS/CloudFront", "Requests", "DistributionId", var.cloudfront_distribution_id, "Region", "Global", { label = "Requests" }],
        ]
      }
    },
    {
      type = "metric", x = 0, y = 60, width = 12, height = 6
      properties = {
        title   = "CloudFront cache hit rate (needs additional metrics)"
        region  = var.cloudfront_metrics_region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Average"
        metrics = [
          ["AWS/CloudFront", "CacheHitRate", "DistributionId", var.cloudfront_distribution_id, "Region", "Global", { label = "Cache hit rate %" }],
        ]
      }
    },
    {
      type = "metric", x = 12, y = 60, width = 12, height = 6
      properties = {
        title   = "CloudFront 4xx/5xx error rate"
        region  = var.cloudfront_metrics_region
        view    = "timeSeries"
        stacked = false
        period  = 300
        stat    = "Average"
        metrics = [
          ["AWS/CloudFront", "4xxErrorRate", "DistributionId", var.cloudfront_distribution_id, "Region", "Global", { label = "4xx %" }],
          ["AWS/CloudFront", "5xxErrorRate", "DistributionId", var.cloudfront_distribution_id, "Region", "Global", { label = "5xx %" }],
        ]
      }
    },
  ]
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = var.name

  dashboard_body = jsonencode({
    widgets = concat(
      local.traffic,
      local.ecs,
      local.capacity,
      local.sidekiq,
      local.datastores,
      local.edge,
    )
  })
}

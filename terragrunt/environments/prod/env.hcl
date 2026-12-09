locals {
  project_vars = read_terragrunt_config(find_in_parent_folders("project.hcl")).locals

  environment = { name = "prod", short = "prod" }
  prefix      = "${local.project_vars.project_short}-${local.environment.short}-${local.project_vars.region_short}"

  tags = {
    Project     = local.project_vars.project
    Environment = local.environment.name
    Owner       = local.project_vars.owner
    ManagedBy   = "Terragrunt"
  }

  vpc_cidr           = "10.10.0.0/16"
  az_count           = 3
  single_nat_gateway = false
  enable_flow_log    = true

  root_domain     = local.project_vars.root_domain
  web_subdomain   = "social"
  media_subdomain = "social-media"
  web_domain      = "${local.web_subdomain}.${local.root_domain}"
  media_domain    = "${local.media_subdomain}.${local.root_domain}"

  mastodon_version          = local.project_vars.mastodon_version
  bootstrap_image           = "ghcr.io/mastodon/mastodon:${local.project_vars.mastodon_version}"
  bootstrap_streaming_image = "ghcr.io/mastodon/mastodon-streaming:${local.project_vars.mastodon_version}"
  ecr_repository_names = {
    mastodon  = "${local.project_vars.project_short}-mastodon"
    streaming = "${local.project_vars.project_short}-mastodon-streaming"
  }

  ecs_ondemand = {
    instance_type = "m6i.large"
    min_size      = 2
    max_size      = 6
  }
  ecs_spot = {
    instance_types = ["m6i.large", "m5.large", "m6a.large", "m5a.large", "m5n.large"]
    min_size       = 0
    max_size       = 6
  }
  ecs_node_volume_size_gb             = 30
  ecs_managed_scaling_target_capacity = 90

  services = {
    web = {
      cpu           = 1024
      memory        = 2048
      desired_count = 2
      min_capacity  = 2
      max_capacity  = 6
      threads       = 5
      workers       = 2
    }
    streaming = {
      cpu           = 256
      memory        = 512
      desired_count = 2
      min_capacity  = 2
      max_capacity  = 4
    }
    sidekiq = {
      cpu             = 1024
      memory          = 2048
      desired_count   = 2
      min_capacity    = 2
      max_capacity    = 8
      threads         = 10
      spot_weight     = 2
      ondemand_weight = 1
    }
    sidekiq_scheduler = {
      cpu    = 256
      memory = 768
    }
    migrate = {
      cpu    = 1024
      memory = 2048
    }
  }

  autoscaling = {
    web_cpu_target                 = 60
    web_requests_per_target        = 300
    streaming_cpu_target           = 60
    sidekiq_cpu_target             = 65
    sidekiq_latency_target_seconds = 60
    scale_in_cooldown              = 300
    scale_out_cooldown             = 60
  }

  rds = {
    instance_class          = "db.t4g.medium"
    allocated_storage       = 50
    max_allocated_storage   = 200
    multi_az                = true
    backup_retention_period = 1
    deletion_protection     = true
    skip_final_snapshot     = false
    performance_insights    = true
    monitoring_interval     = 60
    engine_version          = "17"
    family                  = "postgres17"
    major_engine_version    = "17"
    connections_alarm       = 350
  }

  redis = {
    node_type          = "cache.t4g.small"
    num_cache_clusters = 2
    engine_version     = "8.0"
    family             = "valkey8"
  }

  media_bucket_name = "${local.prefix}-media-${local.project_vars.aws_account_id}"
  media = {
    temp_expiration_days       = 1
    noncurrent_expiration_days = 90
    force_destroy              = false
  }
  access_logs_expiration_days = 90

  alb_deletion_protection      = true
  secrets_recovery_window_days = 30
  cloudfront_price_class       = "PriceClass_100"

  alert_emails = local.project_vars.alert_emails

  log_retention_days = 30
  alarm_thresholds = {
    alb_5xx_rate_percent    = 2
    alb_p95_latency_seconds = 1.5
    sidekiq_latency_seconds = 120
    redis_memory_percent    = 80
    rds_cpu_percent         = 80
    rds_free_storage_bytes  = 10737418240
    ses_bounce_rate         = 0.05
    ses_complaint_rate      = 0.001
    pending_tasks_minutes   = 10
  }
}

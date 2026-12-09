terraform {
  source = "tfr:///terraform-aws-modules/ecs/aws//modules/service?version=7.8.0"
}

locals {
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  service = basename(get_terragrunt_dir())
  key     = replace(local.service, "-", "_")
  svc     = local.env.services[local.key]
  prefix  = local.env.prefix
  name    = "${local.env.prefix}-${local.service}"
  region  = local.env.project_vars.aws_region

  is_migrate   = local.service == "migrate"
  is_streaming = local.service == "streaming"
  is_scheduler = local.service == "sidekiq-scheduler"
  has_service  = !local.is_migrate

  log_group = "/ecs/${local.prefix}/${local.is_migrate ? "migrations" : local.service}"

  sidekiq_queues = ["-q", "default,8", "-q", "push,6", "-q", "ingress,4", "-q", "mailers,2", "-q", "pull,1"]

  commands = {
    web               = ["bundle", "exec", "puma", "-C", "config/puma.rb"]
    streaming         = ["node", "./streaming/index.js"]
    sidekiq           = concat(["bundle", "exec", "sidekiq", "-c", tostring(try(local.env.services.sidekiq.threads, 10))], local.sidekiq_queues)
    sidekiq-scheduler = ["bundle", "exec", "sidekiq", "-c", "5", "-q", "scheduler"]
    migrate           = ["bundle", "exec", "rails", "db:migrate"]
  }

  health_commands = {
    web               = ["CMD-SHELL", "curl -s --noproxy localhost localhost:3000/health | grep -q 'OK' || exit 1"]
    streaming         = ["CMD-SHELL", "curl -s --noproxy localhost localhost:4000/api/v1/streaming/health | grep -q 'OK' || exit 1"]
    sidekiq           = ["CMD-SHELL", "ps aux | grep '[s]idekiq' || exit 1"]
    sidekiq-scheduler = ["CMD-SHELL", "ps aux | grep '[s]idekiq' || exit 1"]
  }

  health_start_period = {
    web               = 90
    streaming         = 30
    sidekiq           = 60
    sidekiq-scheduler = 60
  }

  ports = {
    web       = 3000
    streaming = 4000
  }

  db_pool = {
    web               = tostring(try(local.env.services.web.threads, 5))
    streaming         = "10"
    sidekiq           = tostring(try(local.env.services.sidekiq.threads, 10))
    sidekiq-scheduler = "5"
    migrate           = "5"
  }

  service_env = {
    web = {
      PORT                     = "3000"
      BIND                     = "0.0.0.0"
      RAILS_SERVE_STATIC_FILES = "true"
      MAX_THREADS              = tostring(try(local.env.services.web.threads, 5))
      WEB_CONCURRENCY          = tostring(try(local.env.services.web.workers, 2))
    }
    streaming = {
      PORT      = "4000"
      BIND      = "0.0.0.0"
      LOG_LEVEL = "info"
    }
    sidekiq           = {}
    sidekiq-scheduler = {}
    migrate           = {}
  }

  deployment = {
    web               = { min = 100, max = 200 }
    streaming         = { min = 100, max = 200 }
    sidekiq           = { min = 100, max = 200 }
    sidekiq-scheduler = { min = 0, max = 100 }
    migrate           = { min = 100, max = 200 }
  }

  grace_period = {
    web       = 120
    streaming = 60
  }

  app_secret_keys = [
    "SECRET_KEY_BASE",
    "OTP_SECRET",
    "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY",
    "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY",
    "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT",
    "VAPID_PRIVATE_KEY",
    "VAPID_PUBLIC_KEY",
  ]
  smtp_secret_keys = ["SMTP_LOGIN", "SMTP_PASSWORD"]

  capacity_provider_strategy = {
    sidekiq = {
      spot = {
        capacity_provider = "${local.prefix}-spot"
        weight            = try(local.env.services.sidekiq.spot_weight, 4)
        base              = 0
      }
      ondemand = {
        capacity_provider = "${local.prefix}-ondemand"
        weight            = try(local.env.services.sidekiq.ondemand_weight, 1)
        base              = 0
      }
    }
  }
}

dependency "vpc" {
  config_path = "${get_terragrunt_dir()}/../../vpc"

  mock_outputs = {
    private_subnets = ["subnet-00000000000000000", "subnet-11111111111111111", "subnet-22222222222222222"]
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "sg_tasks" {
  config_path = "${get_terragrunt_dir()}/../cluster/sg-tasks"

  mock_outputs = {
    id = "sg-00000000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "cluster" {
  config_path = "${get_terragrunt_dir()}/../cluster"

  mock_outputs = {
    arn                    = "arn:aws:ecs:us-east-1:000000000000:cluster/mock-ecs"
    task_exec_iam_role_arn = "arn:aws:iam::000000000000:role/mock-ecs-task-exec"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "alb" {
  config_path = "${get_terragrunt_dir()}/../../alb"

  mock_outputs = {
    arn_suffix = "app/mock-alb/0000000000000000"
    target_groups = {
      web = {
        arn        = "arn:aws:elasticloadbalancing:us-east-1:000000000000:targetgroup/mock-web/0000000000000000"
        arn_suffix = "targetgroup/mock-web/0000000000000000"
      }
      streaming = {
        arn        = "arn:aws:elasticloadbalancing:us-east-1:000000000000:targetgroup/mock-streaming/1111111111111111"
        arn_suffix = "targetgroup/mock-streaming/1111111111111111"
      }
    }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "rds" {
  config_path = "${get_terragrunt_dir()}/../../rds"

  mock_outputs = {
    db_instance_address                = "mock.cluster-000000000000.us-east-1.rds.amazonaws.com"
    db_instance_port                   = 5432
    db_instance_master_user_secret_arn = "arn:aws:secretsmanager:us-east-1:000000000000:secret:rds!db-mock-AbCdEf"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "redis" {
  config_path = "${get_terragrunt_dir()}/../../redis"

  mock_outputs = {
    replication_group_primary_endpoint_address = "master.mock.000000.use1.cache.amazonaws.com"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "media" {
  config_path = "${get_terragrunt_dir()}/../../media/s3"

  mock_outputs = {
    s3_bucket_id  = "mock-media-000000000000"
    s3_bucket_arn = "arn:aws:s3:::mock-media-000000000000"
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

inputs = {
  name                     = local.name
  family                   = local.name
  create_service           = local.has_service
  cluster_arn              = dependency.cluster.outputs.arn
  requires_compatibilities = ["EC2"]
  network_mode             = "awsvpc"
  cpu                      = local.svc.cpu
  memory                   = local.svc.memory

  ignore_task_definition_changes = true
  enable_execute_command         = true
  enable_ecs_managed_tags        = true
  propagate_tags                 = "SERVICE"
  wait_for_steady_state          = false

  desired_count = local.has_service ? try(local.svc.desired_count, 1) : null

  subnet_ids            = dependency.vpc.outputs.private_subnets
  security_group_ids    = [dependency.sg_tasks.outputs.id]
  create_security_group = false

  create_task_exec_iam_role = false
  task_exec_iam_role_arn    = dependency.cluster.outputs.task_exec_iam_role_arn

  create_tasks_iam_role          = true
  tasks_iam_role_name            = "${local.name}-task"
  tasks_iam_role_use_name_prefix = false
  tasks_iam_role_statements = local.is_streaming ? null : [
    {
      sid       = "MediaBucketList"
      actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
      resources = [dependency.media.outputs.s3_bucket_arn]
    },
    {
      sid       = "MediaObjects"
      actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject", "s3:PutObjectAcl", "s3:GetObjectAcl", "s3:AbortMultipartUpload"]
      resources = ["${dependency.media.outputs.s3_bucket_arn}/*"]
    },
  ]

  deployment_circuit_breaker         = { enable = true, rollback = true }
  deployment_minimum_healthy_percent = local.deployment[local.service].min
  deployment_maximum_percent         = local.deployment[local.service].max
  health_check_grace_period_seconds  = try(local.grace_period[local.service], null)

  ordered_placement_strategy = [
    { type = "spread", field = "attribute:ecs.availability-zone" },
    { type = "binpack", field = "memory" },
  ]

  capacity_provider_strategy = local.has_service ? try(local.capacity_provider_strategy[local.service], {
    ondemand = {
      capacity_provider = "${local.prefix}-ondemand"
      weight            = 1
      base              = 0
    }
  }) : null

  load_balancer = local.service == "web" ? {
    web = {
      container_name   = "web"
      container_port   = 3000
      target_group_arn = dependency.alb.outputs.target_groups["web"].arn
    }
    } : local.is_streaming ? {
    streaming = {
      container_name   = "streaming"
      container_port   = 4000
      target_group_arn = dependency.alb.outputs.target_groups["streaming"].arn
    }
  } : null

  container_definitions = {
    (local.service) = {
      essential              = true
      image                  = local.is_streaming ? local.env.bootstrap_streaming_image : local.env.bootstrap_image
      command                = local.commands[local.service]
      readonlyRootFilesystem = false
      stopTimeout            = 120

      linuxParameters = {
        initProcessEnabled = true
      }

      portMappings = [for p in compact([try(tostring(local.ports[local.service]), "")]) : {
        name          = local.service
        containerPort = tonumber(p)
        protocol      = "tcp"
      }]

      healthCheck = try({
        command     = local.health_commands[local.service]
        interval    = 30
        timeout     = 10
        retries     = 3
        startPeriod = local.health_start_period[local.service]
      }, null)

      environment = [for k, v in merge(
        {
          RAILS_ENV    = "production"
          NODE_ENV     = "production"
          LOCAL_DOMAIN = local.env.web_domain
          DB_HOST      = dependency.rds.outputs.db_instance_address
          DB_PORT      = tostring(dependency.rds.outputs.db_instance_port)
          DB_NAME      = "mastodon"
          DB_USER      = "mastodon"
          DB_SSLMODE   = "require"
          DB_POOL      = local.db_pool[local.service]
          REDIS_URL    = "rediss://${dependency.redis.outputs.replication_group_primary_endpoint_address}:6379"
          REDIS_DRIVER = "ruby"
        },
        local.is_streaming ? {} : {
          S3_ENABLED           = "true"
          S3_BUCKET            = dependency.media.outputs.s3_bucket_id
          S3_REGION            = local.region
          S3_PROTOCOL          = "https"
          S3_HOSTNAME          = "s3.${local.region}.amazonaws.com"
          S3_ALIAS_HOST        = local.env.media_domain
          S3_PERMISSION        = "private"
          SMTP_SERVER          = "email-smtp.${local.region}.amazonaws.com"
          SMTP_PORT            = "587"
          SMTP_AUTH_METHOD     = "plain"
          SMTP_ENABLE_STARTTLS = "always"
          SMTP_FROM_ADDRESS    = "Mastodon <notifications@${local.env.web_domain}>"
          RAILS_LOG_LEVEL      = "warn"
        },
        local.service_env[local.service],
      ) : { name = k, value = v }]

      secrets = concat(
        [{ name = "DB_PASS", valueFrom = "${dependency.rds.outputs.db_instance_master_user_secret_arn}:password::" }],
        local.is_streaming ? [] : [for k in local.app_secret_keys : { name = k, valueFrom = "${dependency.secrets_app.outputs.secret_arn}:${k}::" }],
        local.is_streaming ? [] : [for k in local.smtp_secret_keys : { name = k, valueFrom = "${dependency.secrets_smtp.outputs.secret_arn}:${k}::" }],
      )

      cloudwatch_log_group_name              = local.log_group
      cloudwatch_log_group_retention_in_days = local.env.log_retention_days
      logConfiguration = {
        options = {
          awslogs-group         = local.log_group
          awslogs-region        = local.region
          awslogs-stream-prefix = local.service
        }
      }
    }
  }

  enable_autoscaling       = local.has_service && !local.is_scheduler
  autoscaling_min_capacity = try(local.svc.min_capacity, 1)
  autoscaling_max_capacity = try(local.svc.max_capacity, 1)
  autoscaling_policies = try({
    web = {
      cpu = {
        target_tracking_scaling_policy_configuration = {
          predefined_metric_specification = { predefined_metric_type = "ECSServiceAverageCPUUtilization" }
          target_value                    = local.env.autoscaling.web_cpu_target
          scale_in_cooldown               = local.env.autoscaling.scale_in_cooldown
          scale_out_cooldown              = local.env.autoscaling.scale_out_cooldown
        }
      }
      requests = {
        target_tracking_scaling_policy_configuration = {
          predefined_metric_specification = {
            predefined_metric_type = "ALBRequestCountPerTarget"
            resource_label         = "${dependency.alb.outputs.arn_suffix}/${dependency.alb.outputs.target_groups["web"].arn_suffix}"
          }
          target_value       = local.env.autoscaling.web_requests_per_target
          scale_in_cooldown  = local.env.autoscaling.scale_in_cooldown
          scale_out_cooldown = local.env.autoscaling.scale_out_cooldown
        }
      }
    }
    streaming = {
      cpu = {
        target_tracking_scaling_policy_configuration = {
          predefined_metric_specification = { predefined_metric_type = "ECSServiceAverageCPUUtilization" }
          target_value                    = local.env.autoscaling.streaming_cpu_target
          scale_in_cooldown               = local.env.autoscaling.scale_in_cooldown
          scale_out_cooldown              = local.env.autoscaling.scale_out_cooldown
        }
      }
    }
    sidekiq = {
      cpu = {
        target_tracking_scaling_policy_configuration = {
          predefined_metric_specification = { predefined_metric_type = "ECSServiceAverageCPUUtilization" }
          target_value                    = local.env.autoscaling.sidekiq_cpu_target
          scale_in_cooldown               = local.env.autoscaling.scale_in_cooldown
          scale_out_cooldown              = local.env.autoscaling.scale_out_cooldown
        }
      }
      queue_latency = {
        target_tracking_scaling_policy_configuration = {
          customized_metric_specification = {
            namespace   = "Mastodon/Sidekiq"
            metric_name = "QueueLatency"
            statistic   = "Average"
            dimensions = [
              { name = "Environment", value = local.env.environment.name },
              { name = "Queue", value = "default" },
            ]
          }
          target_value       = local.env.autoscaling.sidekiq_latency_target_seconds
          scale_in_cooldown  = local.env.autoscaling.scale_in_cooldown
          scale_out_cooldown = local.env.autoscaling.scale_out_cooldown
        }
      }
    }
  }[local.service], {})
}

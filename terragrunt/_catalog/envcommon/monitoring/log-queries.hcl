terraform {
  source = "tfr:///terraform-aws-modules/cloudwatch/aws//wrappers/query-definition?version=6.0.0"
}

locals {
  env    = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  prefix = local.env.prefix

  group_names = {
    web               = "/ecs/${local.env.prefix}/web"
    streaming         = "/ecs/${local.env.prefix}/streaming"
    sidekiq           = "/ecs/${local.env.prefix}/sidekiq"
    sidekiq_scheduler = "/ecs/${local.env.prefix}/sidekiq-scheduler"
    migrations        = "/ecs/${local.env.prefix}/migrations"
  }
}

dependencies {
  paths = [
    "${get_terragrunt_dir()}/../../ecs/web",
    "${get_terragrunt_dir()}/../../ecs/streaming",
    "${get_terragrunt_dir()}/../../ecs/sidekiq",
    "${get_terragrunt_dir()}/../../ecs/sidekiq-scheduler",
    "${get_terragrunt_dir()}/../../ecs/migrate",
  ]
}

inputs = {
  items = {
    errors_over_period = {
      name            = "${local.prefix}/errors-over-period"
      log_group_names = values(local.group_names)
      query_string    = <<-EOT
        fields @timestamp, @log, @logStream, @message
        | filter @message like /(?i)(error|exception|fatal|traceback)/
        | sort @timestamp desc
        | limit 200
      EOT
    }

    error_count_by_service = {
      name            = "${local.prefix}/error-count-by-service"
      log_group_names = values(local.group_names)
      query_string    = <<-EOT
        fields @log, @message
        | filter @message like /(?i)(error|exception|fatal|traceback)/
        | stats count(*) as errors by @log, bin(5m)
        | sort bin(5m) desc
      EOT
    }

    slowest_requests = {
      name            = "${local.prefix}/slowest-requests"
      log_group_names = [local.group_names.web]
      query_string    = <<-EOT
        fields @timestamp, @message
        | filter @message like /Completed/
        | parse @message /Completed (?<status>\d+) .* in (?<duration_ms>\d+)ms/
        | sort duration_ms desc
        | limit 50
      EOT
    }

    top_paths = {
      name            = "${local.prefix}/top-paths"
      log_group_names = [local.group_names.web]
      query_string    = <<-EOT
        fields @message
        | filter @message like /Started /
        | parse @message /Started (?<method>[A-Z]+) "(?<path>[^"?]+)/
        | stats count(*) as requests by method, path
        | sort requests desc
        | limit 25
      EOT
    }

    top_clients = {
      name            = "${local.prefix}/top-clients"
      log_group_names = [local.group_names.web]
      query_string    = <<-EOT
        fields @message
        | filter @message like /Started /
        | parse @message /for (?<client>[0-9a-fA-F:.]+) at/
        | stats count(*) as requests by client
        | sort requests desc
        | limit 25
      EOT
    }

    http_status_breakdown = {
      name            = "${local.prefix}/http-status-breakdown"
      log_group_names = [local.group_names.web]
      query_string    = <<-EOT
        fields @message
        | filter @message like /Completed/
        | parse @message /Completed (?<status>\d+)/
        | stats count(*) as requests by status, bin(5m)
        | sort bin(5m) desc
      EOT
    }

    sidekiq_failed_jobs = {
      name            = "${local.prefix}/sidekiq-failed-jobs"
      log_group_names = [local.group_names.sidekiq, local.group_names.sidekiq_scheduler]
      query_string    = <<-EOT
        fields @timestamp, @logStream, @message
        | filter @message like /(?i)(fail|error|exception)/
        | sort @timestamp desc
        | limit 100
      EOT
    }

    streaming_errors = {
      name            = "${local.prefix}/streaming-errors"
      log_group_names = [local.group_names.streaming]
      query_string    = <<-EOT
        fields @timestamp, @logStream, @message
        | filter @message like /(?i)(error|exception|ECONN|ETIMEDOUT)/
        | sort @timestamp desc
        | limit 100
      EOT
    }

    migrations_output = {
      name            = "${local.prefix}/migrations-output"
      log_group_names = [local.group_names.migrations]
      query_string    = <<-EOT
        fields @timestamp, @logStream, @message
        | sort @timestamp desc
        | limit 500
      EOT
    }
  }
}

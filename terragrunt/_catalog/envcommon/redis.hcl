terraform {
  source = "tfr:///terraform-aws-modules/elasticache/aws//.?version=1.11.2"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "vpc" {
  config_path = "${get_terragrunt_dir()}/../vpc"

  mock_outputs = {
    elasticache_subnet_group_name = "mock-elasticache-subnets"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "sg" {
  config_path = "${get_terragrunt_dir()}/sg"

  mock_outputs = {
    id = "sg-00000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  replication_group_id = "${local.env.prefix}-redis"
  description          = "${local.env.prefix} Mastodon Redis (Sidekiq queues, feeds, streaming)"

  engine         = "valkey"
  engine_version = local.env.redis.engine_version
  node_type      = local.env.redis.node_type
  port           = 6379

  num_cache_clusters         = local.env.redis.num_cache_clusters
  automatic_failover_enabled = local.env.redis.num_cache_clusters > 1
  multi_az_enabled           = local.env.redis.num_cache_clusters > 1

  at_rest_encryption_enabled = true
  transit_encryption_enabled = true

  create_subnet_group   = false
  subnet_group_name     = dependency.vpc.outputs.elasticache_subnet_group_name
  create_security_group = false
  security_group_ids    = [dependency.sg.outputs.id]

  create_parameter_group      = true
  parameter_group_name        = "${local.env.prefix}-redis"
  parameter_group_family      = local.env.redis.family
  parameter_group_description = "${local.env.prefix} Mastodon Redis parameters, noeviction because Sidekiq keeps jobs in Redis"
  parameters = [
    { name = "maxmemory-policy", value = "noeviction" },
  ]

  snapshot_retention_limit   = 1
  maintenance_window         = "sun:05:30-sun:06:30"
  snapshot_window            = "02:00-03:00"
  auto_minor_version_upgrade = true
  apply_immediately          = false
}

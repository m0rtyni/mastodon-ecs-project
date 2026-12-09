terraform {
  source = "tfr:///terraform-aws-modules/rds/aws//.?version=7.2.2"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "vpc" {
  config_path = "${get_terragrunt_dir()}/../vpc"

  mock_outputs = {
    database_subnet_group_name = "mock-database-subnets"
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
  identifier = "${local.env.prefix}-postgres"

  engine               = "postgres"
  engine_version       = local.env.rds.engine_version
  family               = local.env.rds.family
  major_engine_version = local.env.rds.major_engine_version
  instance_class       = local.env.rds.instance_class

  allocated_storage     = local.env.rds.allocated_storage
  max_allocated_storage = local.env.rds.max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name                     = "mastodon"
  username                    = "mastodon"
  port                        = 5432
  manage_master_user_password = true

  multi_az               = local.env.rds.multi_az
  create_db_subnet_group = false
  db_subnet_group_name   = dependency.vpc.outputs.database_subnet_group_name
  vpc_security_group_ids = [dependency.sg.outputs.id]
  publicly_accessible    = false

  backup_retention_period    = local.env.rds.backup_retention_period
  backup_window              = "03:00-04:00"
  maintenance_window         = "Sun:04:30-Sun:05:30"
  copy_tags_to_snapshot      = true
  skip_final_snapshot        = local.env.rds.skip_final_snapshot
  deletion_protection        = local.env.rds.deletion_protection
  auto_minor_version_upgrade = true
  apply_immediately          = false

  performance_insights_enabled = local.env.rds.performance_insights
  monitoring_interval          = local.env.rds.monitoring_interval
  create_monitoring_role       = local.env.rds.monitoring_interval > 0
  monitoring_role_name         = "${local.env.prefix}-rds-monitoring"

  enabled_cloudwatch_logs_exports        = ["postgresql", "upgrade"]
  create_cloudwatch_log_group            = true
  cloudwatch_log_group_retention_in_days = local.env.log_retention_days

  create_db_parameter_group       = true
  parameter_group_name            = "${local.env.prefix}-postgres"
  parameter_group_description     = "${local.env.prefix} Mastodon PostgreSQL parameters"
  parameter_group_use_name_prefix = false
  parameters = [
    { name = "rds.force_ssl", value = "1" },
    { name = "log_min_duration_statement", value = "1000" },
    { name = "log_lock_waits", value = "1" },
    { name = "idle_in_transaction_session_timeout", value = "120000" },
    { name = "random_page_cost", value = "1.1" },
  ]
}

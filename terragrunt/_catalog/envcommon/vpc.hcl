terraform {
  source = "tfr:///terraform-aws-modules/vpc/aws//.?version=6.9.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "data" {
  config_path = "${get_terragrunt_dir()}/../data"

  mock_outputs = {
    available_aws_availability_zones_names = ["us-east-1a", "us-east-1b", "us-east-1c"]
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name = "${local.env.prefix}-vpc"
  cidr = local.env.vpc_cidr
  azs  = slice(dependency.data.outputs.available_aws_availability_zones_names, 0, local.env.az_count)

  public_subnets      = [for i in range(local.env.az_count) : cidrsubnet(local.env.vpc_cidr, 8, i)]
  private_subnets     = [for i in range(local.env.az_count) : cidrsubnet(local.env.vpc_cidr, 4, i + 1)]
  database_subnets    = [for i in range(local.env.az_count) : cidrsubnet(local.env.vpc_cidr, 8, 100 + i)]
  elasticache_subnets = [for i in range(local.env.az_count) : cidrsubnet(local.env.vpc_cidr, 8, 110 + i)]

  create_database_subnet_group       = true
  create_elasticache_subnet_group    = true
  create_database_subnet_route_table = true

  enable_nat_gateway     = true
  single_nat_gateway     = local.env.single_nat_gateway
  one_nat_gateway_per_az = !local.env.single_nat_gateway

  enable_dns_hostnames = true
  enable_dns_support   = true

  manage_default_security_group  = true
  default_security_group_ingress = []
  default_security_group_egress  = []

  enable_flow_log                                 = local.env.enable_flow_log
  create_flow_log_cloudwatch_log_group            = local.env.enable_flow_log
  create_flow_log_cloudwatch_iam_role             = local.env.enable_flow_log
  flow_log_cloudwatch_log_group_retention_in_days = local.env.log_retention_days
  flow_log_max_aggregation_interval               = 60
}

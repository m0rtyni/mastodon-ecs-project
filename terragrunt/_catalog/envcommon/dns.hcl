terraform {
  source = "tfr:///terraform-aws-modules/route53/aws//.?version=6.5.1"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependencies {
  paths = ["${dirname(find_in_parent_folders("root.hcl"))}/bootstrap/dns-zone"]
}

dependency "alb" {
  config_path = "${get_terragrunt_dir()}/../alb"

  mock_outputs = {
    dns_name = "mock-alb-000000000.us-east-1.elb.amazonaws.com"
    zone_id  = "Z35SXDOTRQ7X7K"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "cloudfront" {
  config_path = "${get_terragrunt_dir()}/../media/cloudfront"

  mock_outputs = {
    cloudfront_distribution_domain_name = "d00000000000000.cloudfront.net"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  create_zone = false
  name        = local.env.root_domain

  records = {
    web = {
      name = local.env.web_subdomain
      type = "A"
      alias = {
        name                   = dependency.alb.outputs.dns_name
        zone_id                = dependency.alb.outputs.zone_id
        evaluate_target_health = true
      }
    }
    media_a = {
      name = local.env.media_subdomain
      type = "A"
      alias = {
        name                   = dependency.cloudfront.outputs.cloudfront_distribution_domain_name
        zone_id                = "Z2FDTNDATAQYW2"
        evaluate_target_health = false
      }
    }
    media_aaaa = {
      name = local.env.media_subdomain
      type = "AAAA"
      alias = {
        name                   = dependency.cloudfront.outputs.cloudfront_distribution_domain_name
        zone_id                = "Z2FDTNDATAQYW2"
        evaluate_target_health = false
      }
    }
  }
}

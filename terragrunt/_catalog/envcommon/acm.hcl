terraform {
  source = "tfr:///terraform-aws-modules/acm/aws//.?version=6.3.1"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "zone" {
  config_path = "${get_terragrunt_dir()}/../dns-zone"

  mock_outputs = {
    id = "Z00000000000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  domain_name               = local.env.root_domain
  subject_alternative_names = ["*.${local.env.root_domain}"]
  zone_id                   = dependency.zone.outputs.id
  validation_method         = "DNS"
  create_route53_records    = true
  wait_for_validation       = true
  validation_timeout        = "75m"
}

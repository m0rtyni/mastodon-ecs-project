terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/modules/ses-domain"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "zone" {
  config_path = "${dirname(find_in_parent_folders("root.hcl"))}/bootstrap/dns-zone"

  mock_outputs = {
    id = "Z00000000000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  domain                 = local.env.web_domain
  zone_id                = dependency.zone.outputs.id
  configuration_set_name = "${local.env.prefix}-mastodon"
}

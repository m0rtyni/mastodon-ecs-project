terraform {
  source = "tfr:///terraform-aws-modules/route53/aws//.?version=6.5.1"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

inputs = {
  create_zone = true
  name        = local.env.root_domain
  comment     = "${local.env.prefix} zone for ${local.env.root_domain}, delegated from the parent domain"

  records = {
    caa = {
      full_name = local.env.root_domain
      type      = "CAA"
      ttl       = 300
      records = [
        "0 issue \"amazon.com\"",
        "0 issuewild \"amazon.com\""
      ]
    }
  }
}
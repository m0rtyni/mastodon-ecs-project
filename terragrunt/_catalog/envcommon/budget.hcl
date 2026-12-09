terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/modules/budgets"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

inputs = {
  name              = "${local.env.prefix}-monthly-cost"
  limit_amount      = local.env.budget_usd
  subscriber_emails = local.env.alert_emails
}

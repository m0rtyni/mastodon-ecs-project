include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/security-group.hcl"
  expose = true
}

inputs = {
  name        = "${include.envcommon.locals.env.prefix}-lambda"
  description = "Sidekiq metrics Lambda"

  egress_rules = {
    all = {
      ip_protocol = "-1"
      description = "Outbound to Redis and the CloudWatch API"
      cidr_ipv4   = "0.0.0.0/0"
    }
  }
}

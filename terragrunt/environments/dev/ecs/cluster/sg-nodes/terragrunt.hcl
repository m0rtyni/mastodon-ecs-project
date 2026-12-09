include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/security-group.hcl"
  expose = true
}

inputs = {
  name        = "${include.envcommon.locals.env.prefix}-ecs-nodes"
  description = "ECS container instances, reachable through SSM only"

  egress_rules = {
    all = {
      ip_protocol = "-1"
      description = "Outbound for ECS agent, image pulls, SSM and logs"
      cidr_ipv4   = "0.0.0.0/0"
    }
  }
}

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/ecr.hcl"
  expose = true
}

inputs = {
  repository_name = include.envcommon.locals.env.ecr_repository_names.streaming
}

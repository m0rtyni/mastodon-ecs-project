terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/modules/aws-data"
}
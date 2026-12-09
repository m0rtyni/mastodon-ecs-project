output "account_id" {
  description = "AWS account ID of the caller."
  value       = data.aws_caller_identity.current.account_id
}

output "region" {
  description = "Region of the provider."
  value       = data.aws_region.current.region
}

output "available_aws_availability_zones_names" {
  description = "Names of available availability zones in the region."
  value       = data.aws_availability_zones.available.names
}

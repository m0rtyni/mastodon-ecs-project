output "settings" {
  description = "Map of ECS account setting names to the values applied."
  value       = { for k, v in aws_ecs_account_setting_default.this : k => v.value }
}

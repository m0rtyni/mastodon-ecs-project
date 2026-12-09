variable "settings" {
  description = "Map of ECS account setting names to values applied as account defaults."
  type        = map(string)
  default = {
    awsvpcTrunking    = "enabled"
    containerInsights = "enabled"
  }

  validation {
    condition     = alltrue([for k in keys(var.settings) : contains(["awsvpcTrunking", "containerInsights", "serviceLongArnFormat", "taskLongArnFormat", "containerInstanceLongArnFormat", "tagResourceAuthorization", "guardDutyActivate"], k)])
    error_message = "Each key must be a valid ECS account setting name."
  }
}

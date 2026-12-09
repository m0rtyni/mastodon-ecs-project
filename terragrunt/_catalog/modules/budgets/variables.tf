variable "name" {
  description = "Budget name."
  type        = string
}

variable "limit_amount" {
  description = "Monthly spend limit in the budget currency."
  type        = number

  validation {
    condition     = var.limit_amount > 0
    error_message = "limit_amount must be greater than zero."
  }
}

variable "limit_unit" {
  description = "Currency of the budget limit."
  type        = string
  default     = "USD"
}

variable "subscriber_emails" {
  description = "Email addresses notified when a threshold is crossed."
  type        = list(string)

  validation {
    condition     = length(var.subscriber_emails) > 0
    error_message = "At least one subscriber email is required."
  }
}

variable "notifications" {
  description = "Budget notifications: threshold percentage and whether it applies to actual or forecasted spend."
  type = list(object({
    threshold_percent = number
    notification_type = string
  }))
  default = [
    { threshold_percent = 80, notification_type = "ACTUAL" },
    { threshold_percent = 100, notification_type = "ACTUAL" },
    { threshold_percent = 100, notification_type = "FORECASTED" },
  ]

  validation {
    condition     = alltrue([for n in var.notifications : contains(["ACTUAL", "FORECASTED"], n.notification_type)])
    error_message = "notification_type must be ACTUAL or FORECASTED."
  }
}

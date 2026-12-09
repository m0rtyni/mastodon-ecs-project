variable "domain" {
  description = "Domain or subdomain verified as the SES sending identity."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9-]+\\.)+[a-z]{2,}$", var.domain))
    error_message = "domain must be a fully qualified lowercase domain name."
  }
}

variable "zone_id" {
  description = "Route 53 hosted zone ID that receives the DKIM, MAIL FROM and DMARC records."
  type        = string
}

variable "configuration_set_name" {
  description = "Name of the SES configuration set attached to the identity."
  type        = string
}

variable "mail_from_subdomain" {
  description = "Label prepended to the domain for the custom MAIL FROM domain."
  type        = string
  default     = "bounce"
}

variable "dmarc_policy" {
  description = "DMARC policy published for the domain: none, quarantine or reject."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["none", "quarantine", "reject"], var.dmarc_policy)
    error_message = "dmarc_policy must be none, quarantine or reject."
  }
}

variable "dns_ttl" {
  description = "TTL in seconds for the DNS records created by the module."
  type        = number
  default     = 600
}

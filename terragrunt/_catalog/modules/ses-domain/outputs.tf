output "identity_arn" {
  description = "ARN of the SES domain identity."
  value       = aws_sesv2_email_identity.this.arn
}

output "configuration_set_name" {
  description = "Name of the SES configuration set."
  value       = aws_sesv2_configuration_set.this.configuration_set_name
}

output "configuration_set_arn" {
  description = "ARN of the SES configuration set."
  value       = aws_sesv2_configuration_set.this.arn
}

output "smtp_endpoint" {
  description = "SES SMTP endpoint for the current region."
  value       = "email-smtp.${data.aws_region.current.region}.amazonaws.com"
}

output "mail_from_domain" {
  description = "Custom MAIL FROM domain."
  value       = aws_sesv2_email_identity_mail_from_attributes.this.mail_from_domain
}

output "dkim_records" {
  description = "DKIM CNAME records to publish when the zone is not managed by this stack."
  value = [
    for token in aws_sesv2_email_identity.this.dkim_signing_attributes[0].tokens : {
      name  = "${token}._domainkey.${var.domain}"
      type  = "CNAME"
      value = "${token}.dkim.amazonses.com"
    }
  ]
}

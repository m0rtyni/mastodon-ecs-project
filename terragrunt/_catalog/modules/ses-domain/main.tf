data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

resource "aws_sesv2_configuration_set" "this" {
  configuration_set_name = var.configuration_set_name

  delivery_options {
    tls_policy = "REQUIRE"
  }

  reputation_options {
    reputation_metrics_enabled = true
  }

  sending_options {
    sending_enabled = true
  }
}

resource "aws_sesv2_configuration_set_event_destination" "cloudwatch" {
  configuration_set_name = aws_sesv2_configuration_set.this.configuration_set_name
  event_destination_name = "cloudwatch"

  event_destination {
    enabled              = true
    matching_event_types = ["SEND", "DELIVERY", "BOUNCE", "COMPLAINT", "REJECT"]

    cloud_watch_destination {
      dimension_configuration {
        dimension_name          = "ses:configuration-set"
        dimension_value_source  = "MESSAGE_TAG"
        default_dimension_value = var.configuration_set_name
      }
    }
  }
}

resource "aws_sesv2_email_identity" "this" {
  email_identity         = var.domain
  configuration_set_name = aws_sesv2_configuration_set.this.configuration_set_name

  dkim_signing_attributes {
    next_signing_key_length = "RSA_2048_BIT"
  }
}

resource "aws_sesv2_email_identity_mail_from_attributes" "this" {
  email_identity         = aws_sesv2_email_identity.this.email_identity
  behavior_on_mx_failure = "USE_DEFAULT_VALUE"
  mail_from_domain       = "${var.mail_from_subdomain}.${var.domain}"
}

resource "aws_route53_record" "dkim" {
  count = 3

  zone_id         = var.zone_id
  name            = "${aws_sesv2_email_identity.this.dkim_signing_attributes[0].tokens[count.index]}._domainkey.${var.domain}"
  type            = "CNAME"
  ttl             = var.dns_ttl
  records         = ["${aws_sesv2_email_identity.this.dkim_signing_attributes[0].tokens[count.index]}.dkim.amazonses.com"]
  allow_overwrite = true
}

resource "aws_route53_record" "mail_from_mx" {
  zone_id         = var.zone_id
  name            = aws_sesv2_email_identity_mail_from_attributes.this.mail_from_domain
  type            = "MX"
  ttl             = var.dns_ttl
  records         = ["10 feedback-smtp.${data.aws_region.current.region}.amazonses.com"]
  allow_overwrite = true
}

resource "aws_route53_record" "mail_from_spf" {
  zone_id         = var.zone_id
  name            = aws_sesv2_email_identity_mail_from_attributes.this.mail_from_domain
  type            = "TXT"
  ttl             = var.dns_ttl
  records         = ["v=spf1 include:amazonses.com ~all"]
  allow_overwrite = true
}

resource "aws_route53_record" "dmarc" {
  zone_id         = var.zone_id
  name            = "_dmarc.${var.domain}"
  type            = "TXT"
  ttl             = var.dns_ttl
  records         = ["v=DMARC1; p=${var.dmarc_policy}"]
  allow_overwrite = true
}

terraform {
  source = "tfr:///terraform-aws-modules/cloudfront/aws//.?version=6.8.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "data" {
  config_path = "${get_terragrunt_dir()}/../../data"

  mock_outputs = {
    region = "us-east-1"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "destroy"]
}

dependency "acm" {
  config_path = "${dirname(find_in_parent_folders("root.hcl"))}/bootstrap/acm"

  mock_outputs = {
    acm_certificate_arn = "arn:aws:acm:us-east-1:000000000000:certificate/00000000-0000-0000-0000-000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "destroy"]
}

dependency "logs_bucket" {
  config_path = "${get_terragrunt_dir()}/../../logs-bucket"

  mock_outputs = {
    s3_bucket_bucket_domain_name = "mock-access-logs-bucket.s3.amazonaws.com"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "destroy"]
}

inputs = {
  comment             = "${local.env.prefix} Mastodon media"
  enabled             = true
  is_ipv6_enabled     = true
  http_version        = "http2and3"
  price_class         = local.env.cloudfront_price_class
  aliases             = [local.env.media_domain]
  wait_for_deployment = false

  origin_access_control = {
    s3 = {
      name             = "${local.env.prefix}-media-oac"
      origin_type      = "s3"
      signing_behavior = "always"
      signing_protocol = "sigv4"
    }
  }

  origin = {
    media = {
      domain_name               = "${local.env.media_bucket_name}.s3.${dependency.data.outputs.region}.amazonaws.com"
      origin_access_control_key = "s3"
    }
  }

  default_cache_behavior = {
    target_origin_id           = "media"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = "658327ea-f89d-4fab-a63d-7e88639e58f6"
    origin_request_policy_id   = "88a5eaf4-2fd4-4709-b370-b4c650ea3fcf"
    response_headers_policy_id = "60669652-455b-4ae9-85a4-c4c02393f86c"
  }

  viewer_certificate = {
    acm_certificate_arn      = dependency.acm.outputs.acm_certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  logging_config = {
    bucket = dependency.logs_bucket.outputs.s3_bucket_bucket_domain_name
    prefix = "cloudfront/"
  }

  create_monitoring_subscription = true
}

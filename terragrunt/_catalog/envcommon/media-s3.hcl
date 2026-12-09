terraform {
  source = "tfr:///terraform-aws-modules/s3-bucket/aws//.?version=5.18.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "data" {
  config_path = "${get_terragrunt_dir()}/../../data"

  mock_outputs = {
    account_id = "000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "cloudfront" {
  config_path = "${get_terragrunt_dir()}/../cloudfront"

  mock_outputs = {
    cloudfront_distribution_id = "E00000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  bucket        = local.env.media_bucket_name
  force_destroy = local.env.media.force_destroy

  control_object_ownership = true
  object_ownership         = "BucketOwnerPreferred"

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true

  attach_deny_insecure_transport_policy = true
  attach_policy                         = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCloudFrontServicePrincipalRead"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "arn:aws:s3:::${local.env.media_bucket_name}/*"
      Condition = {
        StringEquals = {
          "AWS:SourceArn" = "arn:aws:cloudfront::${dependency.data.outputs.account_id}:distribution/${dependency.cloudfront.outputs.cloudfront_distribution_id}"
        }
      }
    }]
  })

  versioning = {
    enabled = true
  }

  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm = "AES256"
      }
    }
  }

  cors_rule = [{
    allowed_methods = ["GET", "HEAD"]
    allowed_origins = ["*"]
    allowed_headers = ["*"]
    max_age_seconds = 3600
  }]

  lifecycle_rule = [
    {
      id                                     = "abort-incomplete-multipart"
      enabled                                = true
      abort_incomplete_multipart_upload_days = 1
      filter = {
        prefix = ""
      }
    },
    {
      id      = "expire-import-files"
      enabled = true
      filter = {
        prefix = "imports/"
      }
      expiration = {
        days = local.env.media.temp_expiration_days
      }
    },
    {
      id      = "expire-noncurrent-versions"
      enabled = true
      filter = {
        prefix = ""
      }
      noncurrent_version_expiration = {
        noncurrent_days = local.env.media.noncurrent_expiration_days
      }
    }
  ]
}

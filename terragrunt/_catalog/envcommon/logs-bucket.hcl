terraform {
  source = "tfr:///terraform-aws-modules/s3-bucket/aws//.?version=5.18.0"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "data" {
  config_path = "${get_terragrunt_dir()}/../data"

  mock_outputs = {
    account_id = "000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  bucket        = "${local.env.prefix}-access-logs-${dependency.data.outputs.account_id}"
  force_destroy = local.env.media.force_destroy

  control_object_ownership = true
  object_ownership         = "BucketOwnerPreferred"
  acl                      = "log-delivery-write"

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true

  attach_elb_log_delivery_policy = true
  attach_lb_log_delivery_policy         = true
  attach_deny_insecure_transport_policy = true

  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm = "AES256"
      }
    }
  }

  lifecycle_rule = [{
    id                                     = "expire-access-logs"
    enabled                                = true
    abort_incomplete_multipart_upload_days = 1
    filter = {
      prefix = ""
    }
    expiration = {
      days = local.env.access_logs_expiration_days
    }
  }]
}

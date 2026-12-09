terraform {
  source = "tfr:///terraform-aws-modules/alb/aws//.?version=10.5.1"
}

locals {
  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

dependency "vpc" {
  config_path = "${get_terragrunt_dir()}/../vpc"

  mock_outputs = {
    vpc_id         = "vpc-00000000"
    vpc_cidr_block = "10.0.0.0/16"
    public_subnets = ["subnet-00000000", "subnet-00000001"]
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "acm" {
  config_path = "${dirname(find_in_parent_folders("root.hcl"))}/bootstrap/acm"

  mock_outputs = {
    acm_certificate_arn = "arn:aws:acm:us-east-1:000000000000:certificate/00000000-0000-0000-0000-000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "logs_bucket" {
  config_path = "${get_terragrunt_dir()}/../logs-bucket"

  mock_outputs = {
    s3_bucket_id = "mock-access-logs-bucket"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name               = "${local.env.prefix}-alb"
  load_balancer_type = "application"
  internal           = false

  vpc_id  = dependency.vpc.outputs.vpc_id
  subnets = dependency.vpc.outputs.public_subnets

  enable_deletion_protection = local.env.alb_deletion_protection
  drop_invalid_header_fields = true
  idle_timeout               = 120

  access_logs = {
    bucket = dependency.logs_bucket.outputs.s3_bucket_id
    prefix = "alb"
  }

  security_group_name            = "${local.env.prefix}-alb"
  security_group_use_name_prefix = false
  security_group_ingress_rules = {
    http = {
      from_port   = 80
      to_port     = 80
      ip_protocol = "tcp"
      description = "HTTP from the internet, redirected to HTTPS"
      cidr_ipv4   = "0.0.0.0/0"
    }
    https = {
      from_port   = 443
      to_port     = 443
      ip_protocol = "tcp"
      description = "HTTPS from the internet"
      cidr_ipv4   = "0.0.0.0/0"
    }
  }
  security_group_egress_rules = {
    vpc = {
      ip_protocol = "-1"
      description = "Traffic to targets inside the VPC"
      cidr_ipv4   = dependency.vpc.outputs.vpc_cidr_block
    }
  }

  target_groups = {
    web = {
      name                 = "${local.env.prefix}-web"
      protocol             = "HTTP"
      port                 = 3000
      target_type          = "ip"
      deregistration_delay = 30
      create_attachment    = false
      health_check = {
        enabled             = true
        path                = "/health"
        matcher             = "200"
        interval            = 15
        timeout             = 5
        healthy_threshold   = 2
        unhealthy_threshold = 3
      }
    }
    streaming = {
      name                 = "${local.env.prefix}-streaming"
      protocol             = "HTTP"
      port                 = 4000
      target_type          = "ip"
      deregistration_delay = 30
      create_attachment    = false
      health_check = {
        enabled             = true
        path                = "/api/v1/streaming/health"
        matcher             = "200"
        interval            = 15
        timeout             = 5
        healthy_threshold   = 2
        unhealthy_threshold = 3
      }
    }
  }

  listeners = {
    http = {
      port     = 80
      protocol = "HTTP"
      redirect = {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
    https = {
      port            = 443
      protocol        = "HTTPS"
      ssl_policy      = "ELBSecurityPolicy-TLS13-1-2-2021-06"
      certificate_arn = dependency.acm.outputs.acm_certificate_arn
      forward = {
        target_group_key = "web"
      }
      rules = {
        streaming = {
          priority = 10
          actions = [{
            forward = {
              target_group_key = "streaming"
            }
          }]
          conditions = [{
            path_pattern = {
              values = ["/api/v1/streaming", "/api/v1/streaming/*"]
            }
          }]
        }
      }
    }
  }
}

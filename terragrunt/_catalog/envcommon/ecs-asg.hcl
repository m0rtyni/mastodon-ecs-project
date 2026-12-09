terraform {
  source = "tfr:///terraform-aws-modules/autoscaling/aws//.?version=9.3.2"
}

locals {
  env  = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  kind = replace(basename(get_terragrunt_dir()), "asg-", "")
  spot = local.kind == "spot"

  group          = local.env[local.spot ? "ecs_spot" : "ecs_ondemand"]
  name           = "${local.env.prefix}-ecs-${local.kind}"
  cluster        = "${local.env.prefix}-ecs"
  instance_types = try(local.group.instance_types, [local.group.instance_type])

  ecs_config = join("\n", concat(
    [
      "ECS_CLUSTER=${local.cluster}",
      "ECS_AWSVPC_BLOCK_IMDS=true",
      "ECS_RESERVED_MEMORY=256",
      "ECS_ENABLE_CONTAINER_METADATA=true",
    ],
    local.spot ? ["ECS_ENABLE_SPOT_INSTANCE_DRAINING=true"] : [],
  ))
}

dependency "vpc" {
  config_path = "${get_terragrunt_dir()}/../../vpc"

  mock_outputs = {
    private_subnets = ["subnet-00000000000000000", "subnet-11111111111111111", "subnet-22222222222222222"]
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "sg_nodes" {
  config_path = "${get_terragrunt_dir()}/../cluster/sg-nodes"

  mock_outputs = {
    id = "sg-00000000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name = local.name

  image_id      = "resolve:ssm:/aws/service/ecs/optimized-ami/amazon-linux-2023/recommended/image_id"
  instance_type = local.instance_types[0]

  user_data = base64encode(<<-EOT
    #!/bin/bash
    cat <<'EOF' >> /etc/ecs/ecs.config
    ${local.ecs_config}
    EOF
  EOT
  )

  create_iam_instance_profile = true
  iam_role_name               = "${local.name}-node"
  iam_role_use_name_prefix    = false
  iam_role_description        = "ECS container instance role for ${local.name} (SSM access only, no SSH)"
  iam_role_policies = {
    AmazonSSMManagedInstanceCore        = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
    AmazonEC2ContainerServiceforEC2Role = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
  }

  metadata_options = {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings = [
    {
      device_name = "/dev/xvda"
      ebs = {
        volume_size           = local.env.ecs_node_volume_size_gb
        volume_type           = "gp3"
        encrypted             = true
        delete_on_termination = true
      }
    }
  ]

  enable_monitoring      = false
  update_default_version = true

  vpc_zone_identifier = dependency.vpc.outputs.private_subnets
  security_groups     = [dependency.sg_nodes.outputs.id]

  min_size                        = local.group.min_size
  max_size                        = local.group.max_size
  desired_capacity                = local.group.min_size
  ignore_desired_capacity_changes = true
  protect_from_scale_in           = true
  health_check_type               = "EC2"
  default_instance_warmup         = 120
  capacity_rebalance              = local.spot
  termination_policies            = ["OldestLaunchTemplate", "OldestInstance"]

  enabled_metrics = [
    "GroupDesiredCapacity",
    "GroupInServiceInstances",
    "GroupPendingInstances",
    "GroupTerminatingInstances",
    "GroupTotalInstances",
  ]

  autoscaling_group_tags = {
    AmazonECSManaged = "true"
  }

  tag_specifications = [
    {
      resource_type = "instance"
      tags          = merge(local.env.tags, { Name = local.name })
    },
    {
      resource_type = "volume"
      tags          = merge(local.env.tags, { Name = local.name })
    },
  ]

  use_mixed_instances_policy = local.spot
  mixed_instances_policy = local.spot ? {
    instances_distribution = {
      on_demand_base_capacity                  = 0
      on_demand_percentage_above_base_capacity = 0
      spot_allocation_strategy                 = "price-capacity-optimized"
    }
    launch_template = {
      override = [for t in local.instance_types : { instance_type = t }]
    }
  } : null

  instance_refresh = {
    strategy = "Rolling"
    preferences = {
      min_healthy_percentage       = 100
      max_healthy_percentage       = 200
      instance_warmup              = 120
      scale_in_protected_instances = "Refresh"
      standby_instances            = "Terminate"
      skip_matching                = true
    }
  }
}

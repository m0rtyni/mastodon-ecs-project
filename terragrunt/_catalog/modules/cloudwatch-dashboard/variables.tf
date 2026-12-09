variable "name" {
  description = "Dashboard name."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_-]+$", var.name))
    error_message = "Dashboard name may contain only letters, digits, dashes and underscores."
  }
}

variable "environment" {
  description = "Environment name used as the Environment dimension of the Sidekiq custom metrics."
  type        = string
}

variable "cluster_name" {
  description = "ECS cluster name."
  type        = string
}

variable "service_names" {
  description = "Map of logical service key to ECS service name."
  type        = map(string)
}

variable "alb_arn_suffix" {
  description = "ARN suffix of the application load balancer (the LoadBalancer metric dimension)."
  type        = string
}

variable "target_group_arn_suffixes" {
  description = "Map of logical target group key to target group ARN suffix (the TargetGroup metric dimension)."
  type        = map(string)
}

variable "primary_target_group_key" {
  description = "Key in target_group_arn_suffixes used for the latency widget."
  type        = string
  default     = "web"
}

variable "capacity_provider_names" {
  description = "Map of logical key (for example ondemand, spot) to ECS capacity provider name."
  type        = map(string)
}

variable "autoscaling_group_names" {
  description = "Map of logical key (for example ondemand, spot) to Auto Scaling group name."
  type        = map(string)
}

variable "rds_instance_identifier" {
  description = "RDS instance identifier."
  type        = string
}

variable "redis_node_ids" {
  description = "ElastiCache cache cluster (node) IDs."
  type        = list(string)
}

variable "cloudfront_distribution_id" {
  description = "CloudFront distribution ID serving the media bucket."
  type        = string
}

variable "cloudfront_metrics_region" {
  description = "Region in which CloudFront publishes its metrics."
  type        = string
}

variable "sidekiq_queues" {
  description = "Sidekiq queues published by the metrics Lambda."
  type        = list(string)
}

variable "sidekiq_namespace" {
  description = "CloudWatch namespace of the Sidekiq custom metrics."
  type        = string
  default     = "Mastodon/Sidekiq"
}

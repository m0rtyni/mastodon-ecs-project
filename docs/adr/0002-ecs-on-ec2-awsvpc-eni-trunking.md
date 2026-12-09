# ADR-0002: ECS on EC2 with awsvpc networking and ENI trunking

Status: accepted

## Context

Tasks on ECS/EC2 can use `bridge` (dynamic host ports, shared instance security group), `host`, or `awsvpc` (one ENI per task). Mastodon needs three different network identities: public web through an ALB, a streaming endpoint behind the same ALB, and background workers that only talk to data stores.

Without trunking, the number of awsvpc tasks per instance is bounded by the instance's ENI limit minus one. An `m6i.large` supports 3 ENIs, so only 2 tasks would fit, which defeats bin-packing. Burstable `t3` types cannot be trunked at all.

## Decision

All services use `awsvpc`. The account setting `awsvpcTrunking` is enabled in `bootstrap/ecs-account-settings`, and the node types are trunking-capable families (`m6i`, `m5`, `m6a`, `m5a`, `m5n`).

- The ALB registers targets by IP (`target_type = "ip"`), so health checks and deregistration act on individual tasks and no dynamic port range is opened on the node security group.
- Security groups are attached to the task ENI. The RDS and Redis security groups allow only the `ecs-tasks` security group, and the node security group has no ingress at all.
- Nodes are reachable through SSM Session Manager only. IMDSv2 is required.

## Consequences

- Per-task security groups and flow-log visibility at the task level.
- Slightly slower task start (ENI attachment) than bridge mode.
- Instance types are limited to trunking-capable ones, and the dev environment cannot use `t3.small` to save money. Dev compensates by scaling the node groups to zero and by running a single NAT gateway.
- `bridge` with dynamic ports would be cheaper per node but shares one security group across all tasks, which is why it was rejected.
